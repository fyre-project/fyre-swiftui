#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Lets SwiftUI's own dialogs open and close, so the order of their calls is the real one.
@Suite("Dialogs for files", .oneAtATime)
@MainActor
struct FilePickerTests {
    private struct Answer: Decodable {
        let files: [FilePage.File]
        let cancelled: Bool
    }

    // MARK: - Picking

    @Test("The page gets the files that the user picks, and none when the user cancels")
    func pick() async throws {
        let page = try await FilePage()
        let report = try page.file("report.pdf", "A report")
        let photo = try page.file("photo.png", "A photo")

        let picked = try await pick([report, page.folder, photo], on: page)
        #expect(picked.files.map(\.name) == ["report.pdf", "photo.png"])
        #expect(picked.files.map(\.type) == ["application/pdf", "image/png"])
        #expect(picked.files.map(\.size) == [8, 7])
        #expect(!picked.cancelled)
        let texts = [await page.text(of: picked.files[0]), await page.text(of: picked.files[1])]
        #expect(texts == ["A report", "A photo"])

        let cancelled = try await pick([], on: page)
        #expect(cancelled.files.isEmpty && cancelled.cancelled)
        #expect(try await pick([photo], on: page).files.map(\.name) == ["photo.png"])
        await page.close()
    }

    @Test("The app has access to a picked file until its page goes")
    func access() async throws {
        let page = try await FilePage()
        let first = PickedFile(fileURLWithPath: try page.file("first.pdf", "1").path)
        let second = PickedFile(fileURLWithPath: try page.file("second.pdf", "2").path)

        _ = try await pick([first as URL], on: page)
        #expect(first.isAccessible)
        await page.show("<Text>Next</Text>")
        // The user can still go back to the first page.
        #expect(first.isAccessible)

        _ = try await pick([second as URL], on: page)
        #expect(second.isAccessible)
        page.session.goBack()
        #expect(await waitUntil { page.session.pageURL?.path == "/" })
        await page.show("<Text>In the place of the second page</Text>")
        #expect(await waitUntil { !second.isAccessible })
        #expect(first.isAccessible)
        await page.engine.closeTab(page.session)
        #expect(!first.isAccessible)
        await page.close()
    }

    @Test("A file that is still in iCloud is fetched when the page reads it", arguments: ["picked", "dropped"])
    func fetchesFile(way: String) async throws {
        let page = try await FilePage(
            #"<Text style="frame(width: 300, height: 200).contentShape(.rect).dropDestination(action: dropped)">Here</Text>"#
        )
        // The size is known before the content is there.
        let file = try page.file("notes.txt", "Not here yet!")
        let cloud = Cloud(file: file, content: "From far away")
        NSFileCoordinator.addFilePresenter(cloud)
        defer { NSFileCoordinator.removeFilePresenter(cloud) }

        var record: FilePage.File?
        if way == "picked" {
            record = try await pick([file], on: page).files.first
        } else {
            await page.drop([file as NSURL])
            record = await page.event("dropped")?.files.first
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "Not here yet!")
        #expect(await page.text(of: try #require(record)) == "From far away")
        await page.close()
    }

    @Test("A page cannot read a file that is gone")
    func goneFile() async throws {
        let page = try await FilePage()
        let file = try page.file("notes.txt", "Hello")
        let record = try #require(try await pick([file], on: page).files.first)
        try FileManager.default.removeItem(at: file)
        #expect(await page.read(record.id) == .error(FyreCallError(.notReadable, "The file cannot be read.")))
        await page.close()
    }

    @Test("Only the window whose page asks for a file shows the picker")
    func twoWindows() async throws {
        let page = try await FilePage()
        let other = HostedWindow(FyreView(session: try await page.engine.openTab()), size: CGSize(width: 100, height: 100))
        defer { other.close() }
        #expect(await waitUntil { other.hasAppeared })

        var parents: [NSWindow] = []
        _ = try await pick([try page.file("report.pdf", "A report")], on: page) { parents.append($0) }
        #expect(parents == [page.window.window])
        await page.close()
    }

    @Test("A picker that fails is not one that the user has cancelled")
    func failure() async throws {
        struct Failure: Error {}
        let page = try await FilePage()
        page.window.close()
        let coordinator = page.engine.filePickerCoordinator
        let pick = page.script.startCall("fyre.filePicker", "pick")
        #expect(await waitUntil { coordinator.activeRequest != nil })
        coordinator.completeRequest(id: try #require(coordinator.activeRequest).id, with: .failure(Failure()))

        #expect(await waitUntil { page.script.answer(to: pick) != nil })
        #expect(page.script.answer(to: pick) == .error(FyreCallError(.operation, "The dialog failed.")))
        await page.close()
    }

    @Test("While the picker is open, the page can type and make other calls, until its tab closes")
    func openPicker() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Hello</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.store.root != nil })
        let page = CallingPage(host: host, tabID: session.id)
        let edits = Mutex(0)
        host.onInput { _, _, event in
            if case .editControl = event { edits.withLock { $0 += 1 } }
        }

        let pick = page.startCall("fyre.filePicker", "pick")
        #expect(await waitUntil { engine.filePickerCoordinator.activeRequest != nil })
        #expect(await page.call("nothing") != nil)
        let field = try #require(session.store.root)
        session.editControl(field.id, state: .text(value: "a", selectionEnd: 1))
        #expect(await waitUntil { edits.withLock { $0 } == 1 })
        #expect(page.answer(to: pick) == nil)

        await engine.closeTab(session)
        #expect(await waitUntil { engine.filePickerCoordinator.activeRequest == nil })
        // Another tab still gets its answers, and this one gets none.
        let other = try await engine.openTab(url: URL(string: "https://app.example/"))
        let otherPage = CallingPage(host: host, tabID: other.id)
        #expect(await otherPage.call("nothing") != nil)
        #expect(page.answer(to: pick) == nil)
        await engine.shutdown()
    }

    // MARK: - Photos

    @Test("The photo picker gives the page the photos, and none when the user cancels")
    func photos() async throws {
        let page = try await FilePage()
        let photo = try page.file("IMG_0001.png", "A photo")

        let picked = try await pickPhotos([photo], on: page)
        #expect(picked.files.map(\.name) == ["IMG_0001.png"])
        #expect(picked.files.map(\.type) == ["image/png"])
        #expect(!picked.cancelled)
        #expect(await page.text(of: try #require(picked.files.first)) == "A photo")

        let cancelled = try await pickPhotos([], on: page)
        #expect(cancelled.files.isEmpty && cancelled.cancelled)
        await page.close()
    }

    /// Opens the photo picker of the system, and presses "Add" or "Cancel" in it.
    private func pickPhotos(_ photos: [URL], on page: FilePage) async throws -> Answer {
        let picker = try EmptyPhotoPicker()
        defer { picker.close() }
        let call = page.script.startCall("fyre.filePicker", "pick", #"{"source":"photos","accept":["image/*"]}"#)
        #expect(await waitUntil { page.window.photoPicker != nil })
        try page.window.choose(photos.map { photo in
            let provider = NSItemProvider()
            provider.suggestedName = photo.lastPathComponent
            provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
                completion(photo, false, nil)
                return nil
            }
            return provider
        })
        #expect(await waitUntil { page.script.answer(to: call) != nil && page.window.photoPicker == nil })
        return try answer(page.script.answer(to: call))
    }

    // MARK: - Saving

    @Test("The user chooses where to save a file", arguments: [
        (#"{"name":"report.csv","type":"text/plain","text":"a,b"}"#, "report.csv", "a,b"),
        (#"{"name":"../../Library/data.unknown","base64":"YSxi"}"#, "data.unknown", "a,b"),
    ])
    func save(argument: String, name: String, content: String) async throws {
        let page = try await FilePage()
        let place = page.folder.appending(path: name)
        var names: [String] = []
        let restorePanel = try answerPanels(with: [place]) { panel, _ in names.append(panel.nameFieldStringValue) }
        #expect(await page.script.call("fyre.files", "save", argument) == .value(json: #"{"saved":true}"#))
        restorePanel()
        #expect(names == [name])
        #expect(try String(contentsOf: place, encoding: .utf8) == content)

        let restoreSecondPanel = try answerPanels(with: [])
        #expect(await page.script.call("fyre.files", "save", argument) == .value(json: #"{"saved":false}"#))
        restoreSecondPanel()
        await page.close()
    }

    // MARK: - Modifiers

    @Test("fileImporter gives the page the files that the user chooses")
    func fileImporter() async throws {
        let page = try await FilePage()
        let restorePanel = try answerPanels(with: [try page.file("report.pdf", "A report")])
        defer { restorePanel() }
        page.open("fileImporter(isPresented: attr(open), allowedContentTypes: [.pdf], onCompletion: chosen)")
        let event = try #require(await page.event("chosen"))
        #expect(event.files.map(\.name) == ["report.pdf"])
        #expect(event.text.isEmpty)
        #expect(event.fields["success"] as? Bool == true)
        #expect(!event.json.contains("secret-project") && !event.json.contains("file:"), "\(event.json)")
        #expect(await page.text(of: try #require(event.files.first)) == "A report")
        await page.close()
    }

    @Test("fileExporter saves a text of the page")
    func fileExporter() async throws {
        let page = try await FilePage()
        let place = page.folder.appending(path: "a.json")
        var names: [String] = []
        let restorePanel = try answerPanels(with: [place]) { panel, _ in names.append(panel.nameFieldStringValue) }
        defer { restorePanel() }
        page.open("""
        fileExporter(isPresented: attr(open), item: 'a,b', contentTypes: [.json], defaultFilename: '/tmp/a.json', onCompletion: saved)
        """)
        #expect(try #require(await page.event("saved")).json == #"{"success":true}"#)
        #expect(names == ["a.json"])
        #expect(try String(contentsOf: place, encoding: .utf8) == "a,b")
        await page.close()
    }

    @Test("The name of a file of fileExporter cannot deceive the user", arguments: [
        // The sign turns the rest around, so this would look like "invoiceexe.pdf".
        ("invoice\u{202E}fdp.exe", "[.data]", "invoice_fdp.exe"),
        ("invoice.command", "[.pdf]", "invoice.command.pdf"),
        ("report", "[.commaSeparatedText, .json]", "report.csv"),
    ])
    func exportedName(name: String, types: String, expected: String) async throws {
        let page = try await FilePage()
        var names: [String] = []
        let restorePanel = try answerPanels(with: []) { panel, _ in names.append(panel.nameFieldStringValue) }
        defer { restorePanel() }
        page.open("fileExporter(isPresented: attr(open), item: 'a,b', contentTypes: \(types), defaultFilename: '\(name)')")
        #expect(await page.event("dismiss") != nil)
        #expect(names == [expected])
        await page.close()
    }

    @Test("What fileExporter saves has the mark for files from the internet, or nobody gets it")
    func exportedMark() async throws {
        struct Refusal: Error {}
        let page = try await FilePage()
        let place = try page.file("a.json", "old")
        let restorePanel = try answerPanels(with: [place])
        defer { restorePanel() }
        let style = "fileExporter(isPresented: attr(open), item: 'new', contentTypes: [.json], onCompletion: saved)"

        // macOS writes each real mark into a list of the user, so this one only has the same way to the file.
        defer { FyreFileMark.action.withLock { $0 = { _, _ in } } }
        FyreFileMark.action.withLock { $0 = { _, _ in throw Refusal() } }
        page.open(style)
        #expect(try #require(await page.event("saved")).json == #"{"success":false}"#)
        #expect(try String(contentsOf: place, encoding: .utf8) == "old")

        FyreFileMark.action.withLock { $0 = { file, address in
            _ = address.absoluteString.withCString { setxattr(file.path, "dev.fyre.test", $0, strlen($0), 0, 0) }
        } }
        page.set("open", to: "false")
        page.set("open", to: "true")
        #expect(await waitUntil { page.events.count { $0.name == "saved" } == 2 })
        #expect(page.events.last { $0.name == "saved" }?.json == #"{"success":true}"#)
        #expect(try String(contentsOf: place, encoding: .utf8) == "new")
        var mark = [UInt8](repeating: 0, count: 100)
        let length = getxattr(place.path, "dev.fyre.test", &mark, mark.count, 0, 0)
        #expect(String(decoding: mark.prefix(max(0, length)), as: UTF8.self) == "https://app.example/")
        #expect(try place.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension == false)
        await page.close()
    }

    @Test("A page can still read a file that the user has moved")
    func fileMover() async throws {
        let page = try await FilePage()
        let file = try page.file("report.pdf", "A report")
        let record = try #require(try await pick([file], on: page).files.first)

        // The dialog only opens here. See `answerPanels` for why nobody presses "Move" in it.
        var hasOpened = false
        let restorePanel = try answerPanels(with: []) { _, _ in hasOpened = true }
        defer { restorePanel() }
        page.open("fileMover(isPresented: attr(open), file: '\(record.id)', onCompletion: moved)")
        #expect(await page.event("dismiss") != nil)
        #expect(hasOpened)

        let place = page.folder.appending(path: "moved.pdf")
        try FileManager.default.moveItem(at: file, to: place)
        let element = FyreTransferElement(node: try #require(page.session.store.root), session: page.session)
        element.finishMove(of: record.id, to: place, as: "moved")
        #expect(try #require(await page.event("moved")).json == #"{"success":true}"#)
        #expect(await page.text(of: record) == "A report")
        await page.close()
    }

    @Test("A page can still read the files that the user has moved together")
    func fileMoverOfSeveral() async throws {
        let page = try await FilePage()
        let files = [try page.file("one.txt", "One"), try page.file("two.txt", "Two")]
        let records = try await pick(files, on: page).files

        // As with one file, the dialog only opens here.
        var hasOpened = false
        let restorePanel = try answerPanels(with: []) { _, _ in hasOpened = true }
        defer { restorePanel() }
        let ids = records.map { "'\($0.id)'" }.joined(separator: ", ")
        page.open("fileMover(isPresented: attr(open), files: [\(ids)], onCompletion: moved)")
        #expect(await page.event("dismiss") != nil)
        #expect(hasOpened)

        let places = [page.folder.appending(path: "a.txt"), page.folder.appending(path: "b.txt")]
        for (file, place) in zip(files, places) { try FileManager.default.moveItem(at: file, to: place) }
        let element = FyreTransferElement(node: try #require(page.session.store.root), session: page.session)
        element.finishMoves(of: records.map(\.id), to: places, as: "moved")
        #expect(try #require(await page.event("moved")).json == #"{"success":true}"#)
        #expect(await page.text(of: records[0]) == "One")
        #expect(await page.text(of: records[1]) == "Two")
        await page.close()
    }

    @Test("A page hears that the user has cancelled a dialog for files", arguments: [
        "fileImporter(isPresented: attr(open), allowedContentTypes: [.pdf], onCompletion: done, onCancellation: cancelled)",
        "fileExporter(isPresented: attr(open), item: 'a,b', onCompletion: done, onCancellation: cancelled)",
        "fileMover(isPresented: attr(open), file: '§', onCompletion: done, onCancellation: cancelled)",
    ])
    func cancellation(style: String) async throws {
        let page = try await FilePage()
        let record = try #require(try await pick([try page.file("report.pdf", "A report")], on: page).files.first)
        let restorePanel = try answerPanels(with: [])
        defer { restorePanel() }
        page.open(style.replacingOccurrences(of: "§", with: record.id))
        let event = try #require(await page.event("cancelled"))
        #expect(event.isFromUser && event.json == "{}")
        #expect(!page.events.contains { $0.name == "done" })
        await page.close()
    }

    @Test("Without the file picker, the dialogs of the modifiers stay closed, and the app hears why", arguments: [
        "fileImporter(isPresented: attr(open), allowedContentTypes: [.pdf], onCompletion: done)",
        "fileExporter(isPresented: attr(open), item: 'a,b', onCompletion: done)",
        "fileExporter(isPresented: attr(open), items: ['a', 'b'], onCompletion: done)",
        "fileMover(isPresented: attr(open), file: 'x', onCompletion: done)",
        "fileMover(isPresented: attr(open), files: ['x', 'y'], onCompletion: done)",
        "photosPicker(isPresented: attr(open), selection: attr(photo))",
    ])
    func withoutFilePicker(style: String) async throws {
        var codes: [String] = []
        let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        var hasOpened = false
        let restorePanel = try answerPanels(with: []) { _, _ in hasOpened = true }
        defer { restorePanel() }

        let registry = FyreElementRegistry.standard()
        registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        let page = try await FilePage(#"<Text open="true" style="\#(style)">Hello</Text>"#, registry: registry)
        #expect(await waitUntil { !codes.isEmpty })
        #expect(codes == ["FYRE-CALL-001"])
        #expect(!hasOpened && page.events.isEmpty)
        await page.close()
    }

    @Test("A dialog for files that the user has closed stays closed until the page opens it again", arguments: [
        "fileImporter(isPresented: attr(open), allowedContentTypes: [.pdf])",
        "fileExporter(isPresented: attr(open), item: 'a,b')",
        "fileExporter(isPresented: attr(open), items: ['a', 'b'])",
        "fileMover(isPresented: attr(open), file: attr(file))",
        "fileMover(isPresented: attr(open), files: attr(files))",
    ])
    func staysClosed(style: String) async throws {
        let page = try await FilePage("<TextField value=\"\"/><Text>Hello</Text>")
        let record = try #require(try await pick([try page.file("report.pdf", "A report")], on: page).files.first)
        page.set("file", to: record.id)
        page.set("files", to: #"["\#(record.id)"]"#)
        var openings = 0
        let restorePanel = try answerPanels(with: []) { _, _ in openings += 1 }
        defer { restorePanel() }
        func dismissals() -> Int { page.events.count { $0.name == "dismiss" } }

        page.open(style)
        #expect(await waitUntil { dismissals() == 1 })
        // The page changes, and still wants it open.
        page.set("open", to: "1")
        _ = await waitUntilStill { page.events.count + openings }
        #expect(openings == 1)
        page.set("open", to: "false")
        page.set("open", to: "true")
        #expect(await waitUntil { dismissals() == 2 })
        #expect(openings == 2)
        await page.close()
    }

    // MARK: - Helpers

    /// Lets the page ask for files, and the user pick `files`, or press "Cancel" if there are none.
    private func pick(
        _ files: [URL],
        on page: FilePage,
        onShow: @escaping (NSWindow) -> Void = { _ in }
    ) async throws -> Answer {
        let restorePanel = try answerPanels(with: files) { onShow($1) }
        defer { restorePanel() }
        return try answer(await page.script.call("fyre.filePicker", "pick", #"{"multiple":true}"#))
    }

    private func answer(_ response: FyreCallResponse?) throws -> Answer {
        guard case .value(let json) = response else {
            Issue.record("\(String(describing: response))")
            return Answer(files: [], cancelled: false)
        }
        #expect(!json.contains("secret-project") && !json.contains("file:"), "\(json)")
        return try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
    }
}

/// A file that knows whether the app has asked for access to it.
private final class PickedFile: NSURL, @unchecked Sendable {
    private(set) var isAccessible = false

    override func startAccessingSecurityScopedResource() -> Bool {
        isAccessible = true
        return true
    }

    override func stopAccessingSecurityScopedResource() {
        isAccessible = false
    }
}

/// Fetches the content of a file as soon as somebody wants to read it, as iCloud does.
private final class Cloud: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let content: String

    init(file: URL, content: String) {
        presentedItemURL = file
        self.content = content
    }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        if let presentedItemURL { try? Data(content.utf8).write(to: presentedItemURL) }
        reader(nil)
    }
}
#endif
