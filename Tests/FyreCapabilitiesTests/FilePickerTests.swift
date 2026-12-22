#if os(macOS)
import AppKit
import ObjectiveC
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Lets SwiftUI's own `fileImporter` open and close, so the order of its calls is the real one.
@Suite("File picker", .oneAtATime)
@MainActor
struct FilePickerTests {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine

    init() {
        host.registerRoute("/", vml: "<Text>Hello</Text>")
        engine = FyreEngine(host: host)
    }

    @Test("The page gets the files that the user picks, and none when the user cancels")
    func pick() async throws {
        let (page, window) = try await showPage()
        defer { window.close() }
        let report = PickedFile(fileURLWithPath: "/tmp/report.pdf")
        let photo = PickedFile(fileURLWithPath: "/tmp/photo.png")

        #expect(try await pick([report], on: page).files.map(\.name) == ["report.pdf"])
        let cancelled = try await pick([], on: page)
        #expect(cancelled.files.isEmpty && cancelled.cancelled)
        #expect(try await pick([photo], on: page).files.map(\.name) == ["photo.png"])
        await engine.shutdown()
    }

    @Test("A picked file can be read until the engine stops")
    func access() async throws {
        let (page, window) = try await showPage()
        defer { window.close() }
        let report = PickedFile(fileURLWithPath: "/tmp/report.pdf")
        _ = try await pick([report], on: page)
        #expect(report.isAccessible)

        await engine.shutdown()
        #expect(!report.isAccessible)
    }

    @Test("Only the window whose page asks for a file shows the picker")
    func twoWindows() async throws {
        let (page, window) = try await showPage()
        defer { window.close() }
        let (_, otherWindow) = try await showPage()
        defer { otherWindow.close() }

        var parents: [NSWindow] = []
        _ = try await pick([PickedFile(fileURLWithPath: "/tmp/report.pdf")], on: page) { parents.append($0) }
        #expect(parents == [window.window])
        await engine.shutdown()
    }

    @Test("A picker that fails is not one that the user has cancelled")
    func failure() async throws {
        struct Failure: Error {}
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let page = CallingPage(host: host, tabID: session.id)
        let pick = page.startCall("fyre.filePicker", "pick")
        #expect(await waitUntil { engine.filePickerCoordinator.activeRequest != nil })
        let request = try #require(engine.filePickerCoordinator.activeRequest)
        engine.filePickerCoordinator.completeRequest(id: request.id, with: .failure(Failure()))

        #expect(await waitUntil { page.answer(to: pick) != nil })
        #expect(page.answer(to: pick) == .error(FyreCallError(.operation, "The file picker failed.")))
        await engine.shutdown()
    }

    @Test("While the picker is open, the page can type and make other calls, until its tab closes")
    func openPicker() async throws {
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

    private struct Answer: Decodable {
        struct File: Decodable {
            let name: String
        }

        let files: [File]
        let cancelled: Bool
    }

    private func showPage() async throws -> (CallingPage, HostedWindow<FyreView>) {
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 100, height: 100))
        #expect(await waitUntil { window.hasAppeared && session.store.root != nil })
        return (CallingPage(host: host, tabID: session.id), window)
    }

    /// Lets the page ask for files, and the user pick `files`, or press "Cancel" if there are none.
    private func pick(
        _ files: [PickedFile],
        on page: CallingPage,
        onShow: @escaping (NSWindow) -> Void = { _ in }
    ) async throws -> Answer {
        let restorePanel = try answerOpenPanels(with: files, onShow: onShow)
        defer { restorePanel() }
        guard case .value(let json) = await page.call("fyre.filePicker", "pick") else {
            return Answer(files: [], cancelled: false)
        }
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

/// Answers every open panel at once, without showing it: with `files`, or with "Cancel" if there are none.
/// Returns a function that brings the real panel back.
@MainActor
private func answerOpenPanels(with files: [PickedFile], onShow: @escaping (NSWindow) -> Void) throws -> () -> Void {
    let show: @convention(block) (NSOpenPanel, NSWindow, @escaping @convention(block) (Int) -> Void) -> Void = { _, window, answer in
        onShow(window)
        let response: NSApplication.ModalResponse = files.isEmpty ? .cancel : .OK
        DispatchQueue.main.async { answer(response.rawValue) }
    }
    // SwiftUI does not read the public `urls`.
    let pickedFiles: @convention(block) (NSOpenPanel) -> NSArray = { _ in files as NSArray }

    let showMethod = try #require(
        class_getInstanceMethod(NSOpenPanel.self, #selector(NSOpenPanel.beginSheetModal(for:completionHandler:)))
    )
    let filesMethod = try #require(
        class_getInstanceMethod(NSOpenPanel.self, NSSelectorFromString("_securityScopedURLs"))
    )
    let realShow = method_setImplementation(showMethod, imp_implementationWithBlock(show))
    let realFiles = method_setImplementation(filesMethod, imp_implementationWithBlock(pickedFiles))
    return {
        method_setImplementation(showMethod, realShow)
        method_setImplementation(filesMethod, realFiles)
    }
}
#endif
