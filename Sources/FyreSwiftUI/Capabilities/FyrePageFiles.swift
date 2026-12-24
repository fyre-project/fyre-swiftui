import Foundation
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
}

/// The files that a page has got (client-spec 8.2), and its fonts. The next page has its own, and these stay for as long as
/// the user can come back to their page.
@MainActor
final class FyrePageFiles {
    /// Until the first page is there, a tab has none.
    var fonts: FyrePageFonts?
    private var files: [String: FyreUserFile] = [:]

    init(fonts: FyrePageFonts? = nil) {
        self.fonts = fonts
    }

    func add(_ file: FyreUserFile) -> FyreFileRecord {
        let id = UUID().uuidString
        files[id] = file
        let type = UTType(filenameExtension: URL(filePath: file.name).pathExtension)?.preferredMIMEType
        return FyreFileRecord(id: id, name: file.name, type: type ?? "", size: file.size)
    }

    subscript(id: String) -> FyreUserFile? {
        get { files[id] }
        set { files[id] = newValue }
    }

    /// Lets go of everything, because the tab is closed.
    func close() {
        files.removeAll()
        fonts?.close()
    }
}

/// A file that the user has given to a page. The app has access to it for as long as this object is there.
///
/// Only the client itself knows where the file is. The address goes neither to a page nor into a log.
final class FyreUserFile: Sendable {
    private enum Content {
        case original(URL, hasScope: Bool)
        case copy(Data)
    }

    let name: String
    let size: Int
    private let content: Content

    private static let readingQueue = OperationQueue()
    private static let maximumLength = 1 << 20

    /// Returns `nil` for a folder.
    init?(_ url: URL) {
        content = .original(url, hasScope: url.startAccessingSecurityScopedResource())
        name = Self.lastPart(of: url.lastPathComponent)
        // This also knows a file that is still in iCloud.
        let values = try? url.promisedItemResourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        size = values?.fileSize ?? 0
        if values?.isDirectory == true { return nil }
    }

    /// Keeps what is in a file that the system removes again.
    init(copyOf url: URL) throws {
        // Mapped, so that a film does not fill the memory.
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        content = .copy(data)
        size = data.count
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
        case .copy(let data):
            return Data(data.dropFirst(offset).prefix(length))
        case .original(let url, _):
            // The coordinator first fetches a file that is still in iCloud.
            let intent = NSFileAccessIntent.readingIntent(with: url)
            return try await withCheckedThrowingContinuation { continuation in
                NSFileCoordinator().coordinate(with: [intent], queue: Self.readingQueue) { error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        let file = try FileHandle(forReadingFrom: intent.url)
                        try file.seek(toOffset: UInt64(offset))
                        return try file.read(upToCount: length) ?? Data()
                    })
                }
            }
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
        } catch {
            // The page does not get the error itself, which names the folder.
            FyreLoggers.engine.warning("Cannot read a file: \(error.localizedDescription, privacy: .private)")
            throw FyreCallError(.notReadable, "The file cannot be read.")
        }
    }

    @MainActor
    private func save(_ call: FyrePageCall) async throws -> [String: Bool] {
        struct Argument: Decodable {
            let name: String
            let type, text: String?
            let base64: Data?
        }
        let argument = try call.argument(as: Argument.self)
        let contents = [argument.text.map { Data($0.utf8) }, argument.base64].compactMap(\.self)
        guard let data = contents.first, contents.count == 1,
              let file = FyreSavedFile(name: argument.name, mimeType: argument.type, data: data)
        else {
            throw FyreCallError(.data, "To save a file, pass its name, and either a text or base64.")
        }
        let answer = try await call.session.engine.filePickerCoordinator.show(.save(file), in: call.session.id)
        if case .cancelled = answer { return ["saved": false] }
        return ["saved": true]
    }
}
