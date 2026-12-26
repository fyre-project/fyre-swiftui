#if !os(watchOS) && !os(tvOS)
import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The engine takes the files of a form from the events of the client, and reads them while it sends the form. The user
/// chooses them in `FilePickerTests` and `PhotosPickerTests`, and drops or pastes them in `FileTransferTests`.
@MainActor
@Suite("Files in a form", .oneAtATime)
struct FormFileTests {
    private static let form = form(enctype: "multipart/form-data")

    private static func form(action: String = "/send", enctype: String) -> String {
        """
        <WebForm id="form" action="\(action)" method="post" enctype="\(enctype)">
            <Button id="cv" name="cv" style="fileImporter(isPresented: attr(choosing), allowedContentTypes: [.data], onCompletion: chosen)">
                Choose your CV
            </Button>
            <Button id="send" type="submit">Send</Button><Button id="reset" type="reset">Start Again</Button>
        </WebForm>
        """
    }

    // MARK: What the server gets

    /// Each name of a file, and how it stands in the data of a form.
    private static let names = [
        ("report.pdf", "report.pdf"), ("a \"b\" 100%.txt", "a %22b%22 100%.txt"), ("two\r\nlines.txt", "two%0D%0Alines.txt"),
        ("👩‍👧 é.png", "👩‍👧 é.png"), ("notes", "notes"),
    ]

    @Test("The server gets each file as the user has chosen it, with its name and its type")
    func severalFiles() async throws {
        let page = try await FilePage(Self.form)
        let content = Data([UInt8](0...255)) + Data("\r\n--a--\r\n\r\n".utf8)
        let files = try Self.names.map { try page.file($0.0, content) } + [page.file("empty.txt", "")]
        // Nobody can trust the date of a file.
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: files[0].path)
        page.choose(files)
        let parts = await page.send()
        let types = ["application/pdf", "text/plain", "text/plain", "image/png", "application/octet-stream"]
        #expect(parts == zip(Self.names, types).map { name, type in
            FormPart(name: "cv", fileName: name.1, type: type, content: content)
        } + [FormPart(name: "cv", fileName: "empty.txt", type: "text/plain", content: Data())])
        await page.close()
    }

    @Test("Without `multipart/form-data`, the server only gets the names")
    func onlyNames() async throws {
        let page = try await FilePage(Self.form(enctype: "application/x-www-form-urlencoded"))
        try page.choose(Self.names.map { try page.file($0.0, "Hello") })
        page.press("send")
        #expect(await waitUntil { page.requests.count == 1 })
        #expect(page.requests.first?.formData.map(\.value) == Self.names.map(\.0))
        await page.close()
    }

    /// The standard wants it like this.
    private static let nothing = [FormPart(name: "cv", fileName: "", type: "application/octet-stream", content: Data())]

    @Test("Without a file, the server gets an empty one, also after `reset`")
    func noFile() async throws {
        let page = try await FilePage(Self.form)
        #expect(await page.send() == Self.nothing)
        await page.goBack()
        try page.choose([page.file("cv.txt", "Ada")])
        page.press("reset")
        #expect(await page.send() == Self.nothing)
        await page.close()
    }

    @Test("Another choice takes the place of the first one, and one that fails does not")
    func anotherChoice() async throws {
        let page = try await FilePage(Self.form)
        try page.choose([page.file("old.txt", "1")])
        try page.choose([page.file("new.txt", "2")])
        page.choose(.failure(CocoaError(.fileReadUnknown)))
        // It is gone before the client has seen it.
        page.choose([page.folder.appending(path: "gone.txt")])
        #expect(await page.send().map(\.fileName) == ["new.txt"])
        #expect(page.events.map { $0.fields["success"] as? Bool } == [true, true, false, false])
        await page.close()
    }

    @Test("Of a link to a file, the server gets the whole file")
    func link() async throws {
        let page = try await FilePage(Self.form)
        let link = page.folder.appending(path: "link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: page.file("a.txt", "More than the link itself"))
        page.choose([link])
        #expect(await page.send() == [
            FormPart(name: "cv", fileName: "link.txt", type: "text/plain", content: Data("More than the link itself".utf8)),
        ])
        await page.close()
    }

    // MARK: While the form is sent

    @Test("If a file is gone, nothing is sent and the user hears it. When it is back, they can try again")
    func missingFile() async throws {
        let page = try await FilePage(Self.form)
        let file = try page.file("cv.txt", "Ada")
        page.choose([file])
        try FileManager.default.removeItem(at: file)
        page.press("send")
        #expect(await waitUntil { page.session.lastNavigationError != nil })
        #expect(page.requests.isEmpty)

        _ = try page.file("cv.txt", "Ada")
        page.session.retry()
        #expect(await waitUntil { page.requests.count == 1 })
        #expect(page.requests.first?.formParts.map(\.content) == [Data("Ada".utf8)])
        // Nothing has been sent before, so nobody has to ask the user.
        #expect(page.session.activeDialog == nil)
        await page.close()
    }

    @Test("Of a file that has changed since the choice, nothing is sent", arguments: ["Ada Lovelace", "A"])
    func changedFile(content: String) async throws {
        let page = try await FilePage(Self.form)
        try page.choose([page.file("cv.txt", "Ada")])
        _ = try page.file("cv.txt", content)
        page.press("send")
        #expect(await waitUntil { page.session.lastNavigationError != nil })
        #expect(page.requests.isEmpty)
        // The user can choose the new one.
        try page.choose([page.file("cv.txt", content)])
        #expect(await page.send().map(\.content) == [Data(content.utf8)])
        await page.close()
    }

    @Test("A server never gets the parts of two versions of a file")
    func twoVersions() async throws {
        let page = try await FilePage(Self.form)
        let file = try page.file("film.mov", Data(repeating: 1, count: 3 << 20))
        let owner = SlowOwner(of: file)
        page.choose([file])
        page.press("send")
        #expect(await waitUntil { owner.waitingReaders == 1 })
        owner.letRead()
        #expect(await waitUntil { owner.waitingReaders == 1 })
        try Data(repeating: 2, count: 3 << 20).write(to: file)
        owner.letEverybodyRead()
        #expect(await waitUntil { page.session.lastNavigationError != nil || !page.requests.isEmpty })
        #expect(page.requests.isEmpty)
        await page.close()
    }

    @Test("A form that the user sends twice arrives once")
    func sentTwice() async throws {
        let page = try await FilePage(Self.form)
        let file = try page.file("cv.txt", "Ada")
        let owner = SlowOwner(of: file)
        page.choose([file])
        for _ in 1...2 {
            page.press("send")
            #expect(await waitUntil { owner.waitingReaders == 1 })
        }
        owner.letEverybodyRead()
        #expect(await waitUntil { page.session.store.root != nil && page.node("send") == nil })
        #expect(page.requests.map(\.formParts) == [
            [FormPart(name: "cv", fileName: "cv.txt", type: "text/plain", content: Data("Ada".utf8))],
        ])
        #expect(page.session.lastNavigationError == nil)
        await page.close()
    }

    @Test("A script can take the form off the page while it is sent")
    func removedForm() async throws {
        let page = try await FilePage(Self.form)
        let content = Data(repeating: 7, count: 2 << 20)
        let file = try page.file("film.mov", content)
        let owner = SlowOwner(of: file)
        page.choose([file])
        page.press("send")
        #expect(await waitUntil { owner.waitingReaders == 1 })
        page.host.emitOps(tabID: page.session.id, ops: [.removeNode(nodeID: try #require(page.node("form")).id)])
        #expect(await waitUntil { page.node("form") == nil })
        owner.letEverybodyRead()
        #expect(await waitUntil { page.requests.count == 1 }, "\(page.session.lastNavigationError ?? "")")
        #expect(page.requests.first?.formParts.map(\.content) == [content])
        await page.close()
    }

    // MARK: Access

    @Test("The app has access to a file while the form is sent, and not after its page is gone")
    func access() async throws {
        let page = try await FilePage(Self.form)
        let file = ForeignFile(fileURLWithPath: try page.file("cv.txt", "Ada").path)
        let owner = SlowOwner(of: file as URL)
        page.choose([file as URL])
        page.press("send")
        #expect(await waitUntil { owner.waitingReaders == 1 })
        #expect(file.isAccessible)
        let root = page.session.store.root
        owner.letEverybodyRead()
        #expect(await waitUntil { page.session.store.root !== root })
        #expect(page.session.lastNavigationError == nil)
        // The user can still go back to the form.
        #expect(file.isAccessible)
        page.host.loadVML("<Text>Start</Text>", into: page.session.id, presentationHint: .popToRoot)
        #expect(await waitUntil { !file.isAccessible })
        await page.close()
    }

    @Test("When the tab closes, nobody waits for a file from iCloud any more")
    func closedTab() async throws {
        let page = try await FilePage(Self.form)
        let file = ForeignFile(fileURLWithPath: try page.file("cv.txt", "Ada").path)
        let owner = SlowOwner(of: file as URL)
        page.choose([file as URL])
        page.press("send")
        #expect(await waitUntil { owner.waitingReaders == 1 })
        await page.engine.closeTab(page.session)
        #expect(await waitUntil { !file.isAccessible })
        await page.close()
    }

    // MARK: Large files

    @Test("A film of several gigabytes goes through in parts, and is never in the memory as a whole", arguments: [false, true])
    func film(isCopy: Bool) async throws {
        let page = try await FilePage(Self.form)
        let size = 6 << 30
        let place = try page.file("film.mov", "")
        let film = try FileHandle(forWritingTo: place)
        // Only the end takes space on the disk.
        try film.seek(toOffset: UInt64(size - 3))
        try film.write(contentsOf: Data("end".utf8))
        try film.close()

        // A photo picker hands over a copy that the system removes again.
        let file = try #require(try isCopy ? FyreUserFile(copyOf: place) : FyreUserFile(place))
        if isCopy { try FileManager.default.removeItem(at: place) }
        let record = page.session.pageFiles.add(file)
        #expect(record.size == size && record.name == "film.mov" && record.type == "video/quicktime")
        #expect(await page.read(record.id, offset: size - 5, length: 1 << 20) == .bytes(Data([0, 0]) + Data("end".utf8)))

        let before = memoryFootprint()
        var most = before
        for part in 0..<300 {
            #expect(try await file.read(offset: part << 20, length: 2 << 20).count == 1 << 20)
            most = max(most, memoryFootprint())
        }
        #expect(most - before < 50 << 20, "\((most - before) >> 20) MB")
        await page.close()
    }

    /// The system often ends an app without a word, so the app could not remove a copy of its own.
    @Test("Nothing of a photo or a film stays on the disk, also if the app ends", arguments: [1 << 20, 100 << 20])
    func keepsNoCopy(minimum: Int) async throws {
        // Other programs use this folder, too. None of their files has this size.
        let folder = FileManager.default.temporaryDirectory
        let size = minimum + Int.random(in: 1_000...1_000_000)
        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
                (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == size
            }.map(\.lastPathComponent)
        }
        let place = folder.appending(path: "fyre-photo-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: place) }
        try Data("start".utf8).write(to: place)
        let photo = try FileHandle(forWritingTo: place)
        try photo.seek(toOffset: UInt64(size - 3))
        try photo.write(contentsOf: Data("end".utf8))
        try photo.close()

        let file = try FyreUserFile(copyOf: place)
        #expect(try files() == [place.lastPathComponent])
        // The system does this as soon as the client has the photo.
        try FileManager.default.removeItem(at: place)
        #expect(try files().isEmpty)
        #expect(file.size == size)
        // A page and a form can read at the same time.
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 1...50 {
                group.addTask { try await file.read(offset: 0, length: 5) == Data("start".utf8) }
                group.addTask { try await file.read(offset: size - 3, length: 1_000) == Data("end".utf8) }
            }
            for try await isRight in group { #expect(isRight) }
        }
    }
}

extension FilePage {
    /// Does what the page's `fileImporter` does when the user has chosen files.
    fileprivate func choose(_ files: [URL]) { choose(.success(files)) }

    fileprivate func choose(_ result: Result<[URL], any Error>) {
        guard let element = node("cv") else { return }
        FyreTransferElement(node: element, session: session).receive(result, as: "chosen")
    }

    /// Presses "Send", and returns what the server gets.
    fileprivate func send() async -> [FormPart] {
        let count = requests.count
        press("send")
        #expect(await waitUntil { self.requests.count > count }, "\(session.lastNavigationError ?? "")")
        return requests.last?.formParts ?? []
    }

    fileprivate func goBack() async {
        session.goBack()
        #expect(await waitUntil { self.node("send") != nil })
    }
}

/// A file outside of the app. It knows whether the app has asked for access to it.
private final class ForeignFile: NSURL, @unchecked Sendable {
    private(set) var isAccessible = false

    override func startAccessingSecurityScopedResource() -> Bool {
        isAccessible = true
        return true
    }

    override func stopAccessingSecurityScopedResource() {
        isAccessible = false
    }
}

/// Lets somebody read a file only when the test says so, as if it had to come from iCloud first.
private final class SlowOwner: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let state = Mutex<(readers: [@Sendable () -> Void], isWaiting: Bool)>(([], true))

    init(of file: URL) {
        presentedItemURL = file
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    var waitingReaders: Int { state.withLock { $0.readers.count } }

    func letRead() {
        let readers = state.withLock { state in
            defer { state.readers = [] }
            return state.readers
        }
        for read in readers { read() }
    }

    func letEverybodyRead() {
        state.withLock { $0.isWaiting = false }
        letRead()
        NSFileCoordinator.removeFilePresenter(self)
    }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let hasToWait = state.withLock { state in
            if state.isWaiting { state.readers.append { reader(nil) } }
            return state.isWaiting
        }
        if !hasToWait { reader(nil) }
    }
}
#endif
