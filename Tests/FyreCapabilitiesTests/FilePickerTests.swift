#if os(macOS)
import AppKit
import ObjectiveC
import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// Lets SwiftUI's own `fileImporter` open and close, so the order of its calls is the real one.
@Suite("File picker", .oneAtATime)
@MainActor
struct FilePickerTests {
    private let coordinator = FyreFilePickerCoordinator()

    @Test("The page gets the files that the user picks, and none when the user cancels")
    func pick() async throws {
        let report = PickedFile(fileURLWithPath: "/tmp/report.pdf")
        let photo = PickedFile(fileURLWithPath: "/tmp/photo.png")
        let answers = try await answersToPage(whenUserPicks: [[report], [], [photo]])

        #expect(answers.map { $0.files.map(\.name) } == [["report.pdf"], [], ["photo.png"]])
        #expect(answers.map(\.cancelled) == [false, true, false])
    }

    @Test("A picked file can be read until the engine stops")
    func access() async throws {
        let report = PickedFile(fileURLWithPath: "/tmp/report.pdf")
        _ = try await answersToPage(whenUserPicks: [[report]])
        #expect(report.isAccessible)

        coordinator.cancelAll()
        #expect(!report.isAccessible)
    }

    private struct Answer: Decodable {
        struct File: Decodable {
            let name: String
        }

        let files: [File]
        let cancelled: Bool
    }

    /// Lets a page ask for files once per element of `picks`. An empty one stands for "Cancel".
    private func answersToPage(whenUserPicks picks: [[PickedFile]]) async throws -> [Answer] {
        let window = HostedWindow(
            Color.clear.modifier(FyreFilePickerPresenter(coordinator: coordinator)),
            size: CGSize(width: 100, height: 100)
        )
        defer { window.close() }

        var answers: [Answer] = []
        for files in picks {
            let restorePanel = try answerOpenPanels(with: files)
            defer { restorePanel() }
            let answer = try await FyreEngine.dispatchCapability(
                FyreFilePickerProvider(coordinator: coordinator),
                method: "pick",
                argumentJSON: "null"
            )
            guard case .value(let json) = answer else { continue }
            answers.append(try JSONDecoder().decode(Answer.self, from: Data(json.utf8)))
        }
        return answers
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
private func answerOpenPanels(with files: [PickedFile]) throws -> () -> Void {
    let show: @convention(block) (NSOpenPanel, NSWindow, @escaping @convention(block) (Int) -> Void) -> Void = { _, _, answer in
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
