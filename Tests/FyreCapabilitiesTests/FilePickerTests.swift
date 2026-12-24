#if os(macOS)
import AppKit
import ObjectiveC
import PhotosUI
import SwiftUI
import Synchronization
import Testing
import FyreBridge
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
        let file = try page.file("notes.txt", "")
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
        #expect(try Data(contentsOf: file).isEmpty)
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
        let call = page.script.startCall("fyre.filePicker", "pick", #"{"source":"photos","accept":["image/*"]}"#)
        var picker: PHPickerViewController?
        #expect(await waitUntil {
            picker = photoPicker(in: page.window.window.attachedSheet)
            return picker != nil
        })
        let results = try photos.map { photo in
            let provider = NSItemProvider()
            provider.suggestedName = photo.lastPathComponent
            provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
                completion(photo, false, nil)
                return nil
            }
            // Only the system can create one, so there is no public way.
            let type = try #require(NSClassFromString("PHPickerResult") as? NSObject.Type)
            let result = type.perform(NSSelectorFromString("alloc")).takeUnretainedValue()
            let initializer = NSSelectorFromString("_initWithItemProvider:itemIdentifier:")
            return result.perform(initializer, with: provider, with: "1").takeUnretainedValue()
        }
        let finish = NSSelectorFromString("_finishPickingWithResults:action:error:")
        let method = try #require(class_getInstanceMethod(PHPickerViewController.self, finish))
        typealias Finish = @convention(c) (AnyObject, Selector, NSArray, Int, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Finish.self)(try #require(picker), finish, results as NSArray, 0, nil)

        #expect(await waitUntil { page.script.answer(to: call) != nil && page.window.window.attachedSheet == nil })
        return try answer(page.script.answer(to: call))
    }

    private func photoPicker(in window: NSWindow?) -> PHPickerViewController? {
        var views = [window?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let picker = view.nextResponder as? PHPickerViewController { return picker }
            views += view.subviews
        }
        return nil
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

    @Test("Without the file picker, the dialogs of the modifiers stay closed, and the app hears why", arguments: [
        "fileImporter(isPresented: attr(open), allowedContentTypes: [.pdf], onCompletion: done)",
        "fileExporter(isPresented: attr(open), item: 'a,b', onCompletion: done)",
        "fileMover(isPresented: attr(open), file: 'x', onCompletion: done)",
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
        "fileMover(isPresented: attr(open), file: attr(file))",
    ])
    func staysClosed(style: String) async throws {
        let page = try await FilePage("<TextField value=\"\"/><Text>Hello</Text>")
        let record = try #require(try await pick([try page.file("report.pdf", "A report")], on: page).files.first)
        page.set("file", to: record.id)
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

/// Answers every panel at once, without showing it: with `files`, or with "Cancel" if there are none.
/// Returns a function that brings the real panel back.
///
/// Only ever cancel the panel of a `fileMover`. SwiftUI asks the real panel for the place, so the file would end up in
/// the Documents folder of whoever runs the test.
@MainActor
private func answerPanels(
    with files: [URL],
    onShow: @escaping (NSSavePanel, NSWindow) -> Void = { _, _ in }
) throws -> () -> Void {
    let show: @convention(block) (NSSavePanel, NSWindow, @escaping @convention(block) (Int) -> Void) -> Void = { panel, window, answer in
        onShow(panel, window)
        let response: NSApplication.ModalResponse = files.isEmpty ? .cancel : .OK
        DispatchQueue.main.async { answer(response.rawValue) }
    }
    // SwiftUI does not read the public `urls`.
    let pickedFiles: @convention(block) (NSOpenPanel) -> NSArray = { _ in files as NSArray }
    let savedFile: @convention(block) (NSSavePanel) -> NSURL? = { _ in files.first as NSURL? }

    let restorers = [
        try replace(#selector(NSSavePanel.beginSheetModal(for:completionHandler:)), of: NSSavePanel.self, by: show),
        try replace(NSSelectorFromString("_securityScopedURLs"), of: NSOpenPanel.self, by: pickedFiles),
        try replace(#selector(getter: NSSavePanel.url), of: NSSavePanel.self, by: savedFile),
        try replace(NSSelectorFromString("_securityScopedURL"), of: NSSavePanel.self, by: savedFile),
    ]
    return { for restore in restorers { restore() } }
}

private func replace(_ selector: Selector, of type: AnyClass, by block: Any) throws -> () -> Void {
    let method = try #require(class_getInstanceMethod(type, selector))
    let real = method_setImplementation(method, imp_implementationWithBlock(block))
    return { method_setImplementation(method, real) }
}
#endif
