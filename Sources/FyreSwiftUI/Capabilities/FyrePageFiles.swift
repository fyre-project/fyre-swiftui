import Foundation
#if !os(tvOS)
import PhotosUI
import SwiftUI
#endif
import Synchronization
import UniformTypeIdentifiers
import FyreBridge

/// What a page learns about a file.
struct FyreFileRecord: Encodable {
    let id: String
    let name: String
    /// The MIME type, or an empty text.
    let type: String
    /// The number of bytes.
    let size: Int

    init(id: String, file: FyreUserFile) {
        self.id = id
        name = file.name
        type = UTType(filenameExtension: URL(filePath: file.name).pathExtension)?.preferredMIMEType ?? ""
        size = file.size
    }
}

/// The files that a page has got (client-spec 8.2), and its fonts. The next page has its own, and these stay for as long as
/// the user can come back to their page.
@MainActor
final class FyrePageFiles {
    /// When the page has begun. It asks again for what the client has from before.
    var start = ContinuousClock.now
    /// Until the first page is there, a tab has none.
    var fonts: FyrePageFonts?
    private var files: [String: FyreUserFile] = [:]
    /// Each ends when the page has heard of what the user has last dropped or pasted on this element.
    var transfers: [FyreNodeID: Task<Void, Never>] = [:]

    init(fonts: FyrePageFonts? = nil) {
        self.fonts = fonts
    }

    /// Whether the user has given files to the page. They can still load.
    var hasFiles: Bool {
        #if !os(tvOS)
        if !loadingPhotos.isEmpty { return true }
        #endif
        return !files.isEmpty
    }

    func add(_ file: FyreUserFile) -> FyreFileRecord {
        let id = UUID().uuidString
        files[id] = file
        return FyreFileRecord(id: id, file: file)
    }

    /// Keeps what the user has chosen, without folders. Returns `nil` if nobody can read one of the files.
    func add(_ addresses: [URL]) -> [FyreFileRecord]? {
        (try? addresses.compactMap { try FyreUserFile($0) })?.map(add)
    }

    subscript(id: String) -> FyreUserFile? {
        get { files[id] }
        set { files[id] = newValue }
    }

    #if !os(tvOS)
    /// The `id` of each photo that the page has got from a `photosPicker`.
    private var photoIDs: [PhotosPickerItem: String] = [:]
    /// The photos that still load. The user can choose more in the meantime.
    private var loadingPhotos: [PhotosPickerItem: Task<FyreUserFile?, Never>] = [:]
    /// Ends when the page has heard which photos the user has just chosen. `nil` if it has already.
    var choice: Task<Void, Never>?
    /// The system hands over a copy of the photo, and fetches one that is still in iCloud. Tests bring their own photos.
    var loadPhoto: @Sendable (PhotosPickerItem) async throws -> FyreUserFile? = { photo in
        // PhotosUI also has an asynchronous function for this. But that one does not end when nobody waits for the photo any more.
        let (loaded, continuation) = AsyncStream.makeStream(of: FyreUserFile.self)
        let progress = photo.loadTransferable(type: FyrePhoto.self) { result in
            switch result {
            case .success(let photo):
                if let photo { continuation.yield(photo.file) }
            case .failure(let error):
                FyreLoggers.engine.warning("Cannot load a photo: \(error.localizedDescription, privacy: .private)")
            }
            continuation.finish()
        }
        continuation.onTermination = { if case .cancelled = $0 { progress.cancel() } }
        return await loaded.first { _ in true }
    }

    func photo(withID id: String) -> PhotosPickerItem? { photoIDs.first { $0.value == id }?.key }

    /// Loads photos. Returns `nil` if one of them cannot be loaded.
    func load(_ photos: [PhotosPickerItem]) async -> [FyreUserFile]? {
        let loading = photos.map(load)
        var files: [FyreUserFile] = []
        for photo in loading {
            guard let file = await photo.value else { return nil }
            files.append(file)
        }
        return files
    }

    /// The same for a `photosPicker`. A photo that the page already has keeps its `id`.
    func add(_ photos: [PhotosPickerItem]) async -> [FyreFileRecord]? {
        let newPhotos = photos.filter { photoIDs[$0] == nil }
        guard let newFiles = await load(newPhotos) else { return nil }
        for (photo, file) in zip(newPhotos, newFiles) where photoIDs[photo] == nil { photoIDs[photo] = add(file).id }
        return photos.compactMap { photo in
            guard let id = photoIDs[photo], let file = files[id] else { return nil }
            return FyreFileRecord(id: id, file: file)
        }
    }

    private func load(_ photo: PhotosPickerItem) -> Task<FyreUserFile?, Never> {
        if let task = loadingPhotos[photo] { return task }
        let task = Task { () -> FyreUserFile? in
            let file = try? await loadPhoto(photo)
            if Task.isCancelled { return nil }
            loadingPhotos[photo] = nil
            return file
        }
        loadingPhotos[photo] = task
        return task
    }

    /// Nobody waits for these photos any more.
    func stopLoading(_ photos: [PhotosPickerItem]) {
        for photo in photos { loadingPhotos.removeValue(forKey: photo)?.cancel() }
    }
    #endif

    /// Lets go of everything, because the tab is closed.
    func close() {
        files.removeAll()
        fonts?.close()
        #if !os(tvOS)
        photoIDs.removeAll()
        stopLoading(Array(loadingPhotos.keys))
        #endif
    }
}

#if !os(tvOS)
/// A photo or a film from the library, of which the system always hands over a copy.
private struct FyrePhoto: Transferable {
    let file: FyreUserFile

    static var transferRepresentation: some TransferRepresentation {
        // With `shouldAttemptToOpenInPlace`, the system would remove the copy while this still runs.
        FileRepresentation(importedContentType: .content) { Self(file: try FyreUserFile(copyOf: $0.file)) }
    }
}
#endif

/// A file that the user has given to a page. The app has access to it for as long as this object is there.
///
/// Only the client itself knows where the file is. The address goes neither to a page nor into a log.
final class FyreUserFile: Sendable {
    private enum Content {
        case original(URL, hasScope: Bool)
        /// The system has removed these two in the meantime. So nothing of them stays on the disk when the app ends.
        case mapped(Data)
        case open(FileHandle)
    }

    let name: String
    let size: Int
    private let content: Content
    /// When the file had last changed before somebody read it for the first time.
    private let firstVersion = Mutex<timespec?>(nil)
    private let reading = Mutex(())

    private static let readingQueue = OperationQueue()
    private static let maximumLength = 1 << 20

    /// Returns `nil` for a folder. Fails if nobody can say how large the file is, for example because it is gone.
    init?(_ url: URL) throws {
        content = .original(url, hasScope: url.startAccessingSecurityScopedResource())
        name = Self.lastPart(of: url.lastPathComponent)
        // This also knows a file that is still in iCloud. Of a link, it would only know the link itself.
        let values = try? url.resolvingSymlinksInPath().promisedItemResourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        size = values?.fileSize ?? 0
        if values?.isDirectory == true { return nil }
        if values?.fileSize == nil { throw CocoaError(.fileReadUnknown) }
    }

    /// Keeps what is in a file that the system removes again.
    init(copyOf url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw CocoaError(.fileReadUnknown) }
        self.size = size
        // An app can only have a few hundred files open, and an iPhone has too little address space to map a long film.
        content = size > 64 << 20
            ? .open(try FileHandle(forReadingFrom: url)) : .mapped(try Data(contentsOf: url, options: .alwaysMapped))
        // The system invents a hidden name if the other app does not name its file.
        name = url.lastPathComponent.hasPrefix(".") ? "file.\(url.pathExtension)" : Self.lastPart(of: url.lastPathComponent)
    }

    deinit {
        if case .original(let url, hasScope: true) = content { url.stopAccessingSecurityScopedResource() }
    }

    /// The file itself, unless the app only has a copy.
    var url: URL? {
        if case .original(let url, _) = content { url } else { nil }
    }

    /// The name without the folders in front of it, on any system.
    static func lastPart(of path: String) -> String {
        path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? ""
    }

    /// Reads at most 1 MiB, and less at the end of the file.
    func read(offset: Int, length: Int) async throws -> Data {
        let length = min(length, Self.maximumLength)
        switch content {
        case .mapped(let data):
            return Data(data.dropFirst(offset).prefix(length))
        case .open(let file):
            // The page and a form can read at the same time.
            return try reading.withLock { _ in try Self.read(file, offset: offset, length: length) }
        case .original(let url, _):
            // Every thread may cancel it.
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            // The coordinator first fetches a file that is still in iCloud. No app has to save its changes for this, because the
            // page has heard how large the file is now.
            let intent = NSFileAccessIntent.readingIntent(with: url, options: .withoutChanges)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    coordinator.coordinate(with: [intent], queue: Self.readingQueue) { error in
                        continuation.resume(with: Result {
                            if let error { throw error }
                            let file = try FileHandle(forReadingFrom: intent.url)
                            try self.checkVersion(of: file)
                            let part = try Self.read(file, offset: offset, length: length)
                            try self.checkVersion(of: file)
                            return part
                        })
                    }
                }
            } onCancel: {
                coordinator.cancel()
            }
        }
    }

    private static func read(_ file: FileHandle, offset: Int, length: Int) throws -> Data {
        try file.seek(toOffset: UInt64(offset))
        return try file.read(upToCount: length) ?? Data()
    }

    /// Fails if somebody has changed the file. Otherwise a page or a server could get parts of two versions.
    private func checkVersion(of file: FileHandle) throws {
        var status = stat()
        guard fstat(file.fileDescriptor, &status) == 0 else { throw CocoaError(.fileReadUnknown) }
        let version = status.st_mtimespec
        let isFirst = firstVersion.withLock { first in
            if first == nil { first = version }
            return first?.tv_sec == version.tv_sec && first?.tv_nsec == version.tv_nsec
        }
        guard isFirst, status.st_size == size else {
            throw FyreCallError(.notReadable, "The file has changed since the user has chosen it.")
        }
    }
}

/// Lets a page read its files and save new ones. It comes and goes with the file picker.
struct FyreFilesProvider: FyreCustomCapability {
    let capabilityID = FyreCapabilityID.files

    func respond(to call: FyrePageCall) async throws -> (any Encodable)? {
        switch call.method {
        case "read": try await read(call)
        case "save": try await save(call)
        default: throw FyreCallError(.notFound, "'\(capabilityID)' has no method '\(call.method)'.")
        }
    }

    @MainActor
    private func read(_ call: FyrePageCall) async throws -> Data {
        struct Argument: Decodable {
            let id: String
            let offset, length: Int
        }
        let argument = try call.argument(as: Argument.self)
        guard argument.offset >= 0, argument.length >= 0 else {
            throw FyreCallError(.data, "A part of a file cannot start or end before the file.")
        }
        guard let file = call.session.pageFiles[argument.id] else {
            throw FyreCallError(.notFound, "This page has no such file.")
        }
        do {
            return try await file.read(offset: argument.offset, length: argument.length)
        } catch let error as FyreCallError {
            throw error
        } catch {
            // The page does not get the error itself, which names the folder.
            FyreLoggers.engine.warning("Cannot read a file: \(error.localizedDescription, privacy: .private)")
            throw FyreCallError(.notReadable, "The file cannot be read.")
        }
    }

    @MainActor
    private func save(_ call: FyrePageCall) async throws -> [String: Bool] {
        #if os(watchOS)
        throw FyreCallError(.notFound, "An Apple Watch has no dialog in which the user could save a file.")
        #else
        struct Argument: Decodable {
            let name: String
            let type, text: String?
            let base64: Data?
        }
        let argument = try call.argument(as: Argument.self)
        let contents = [argument.text.map { Data($0.utf8) }, argument.base64].compactMap(\.self)
        guard let data = contents.first, contents.count == 1 else {
            throw FyreCallError(.data, "To save a file, pass its name, and either a text or base64.")
        }
        // A page can deceive the user with a name as well as a server.
        let name = FyreFileName(argument.name, mimeType: argument.type, in: call.session.appLocale).text
        guard let file = await FyreFileFolder.shared.write(data, as: name, from: call.url) else {
            throw FyreCallError(.operation, "The file cannot be written.")
        }
        defer { Task { await FyreFileFolder.shared.remove(file) } }
        let answer = try await call.session.engine.filePickerCoordinator.show(.save(file), in: call.session.id)
        if case .cancelled = answer { return ["saved": false] }
        return ["saved": true]
        #endif
    }
}
