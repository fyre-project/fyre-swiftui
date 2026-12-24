#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Typing

    @Test("What a text field shows when the answers of the page are late")
    @MainActor
    func typingScenarios() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("store/sequence_and_atomicity.json")).objects("typing_scenarios")
            // The others are for a client that sends a word only when it is finished.
            .filter { try $0.optional("client") != "waits_for_the_word" }
        #expect(scenarios.count == 17)
        for scenario in scenarios {
            let id = try scenario.string("id")
            // SwiftUI's rich text editor hands over an unfinished word by itself.
            for isRichText in scenario.has("client") ? [false, true] : [false] {
                let page = try await TextFieldPage(isRichText: isRichText)
                for (index, step) in try scenario.objects("steps").enumerated() {
                    try await page.run(step, place: "\(id), step \(index + 1), rich text: \(isRichText)")
                }
                let composed = try scenario.objects("steps").filter { $0.has("ime") }
                    .map { "\(try $0.string("ime")) \(try $0.string("text"))" }
                #expect(page.sentCompositions == composed, "\(id)")
                await page.close()
            }
        }
    }
}

/// An empty text field, node 4 below node 1, that has the focus. The test is the engine and the user.
@MainActor
private final class TextFieldPage {
    /// Shows a number next to the page. Once it shows, everything that happened to the page before shows, too.
    @Observable
    final class Clock {
        var time = 0
        @ObservationIgnored var shownTime = 0
    }

    struct Content: View {
        let session: FyreTabSession
        let clock: Clock

        var body: some View {
            SwiftUI.VStack {
                FyreView(session: session)
                SwiftUI.Text("\(clock.time)")
                    .onChange(of: clock.time) { clock.shownTime = clock.time }
            }
        }
    }

    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let clock = Clock()
    private let window: HostedWindow<Content>
    private let isRichText: Bool
    private var sequence: UInt64 = 1
    private var seenEdits = 0

    init(isRichText: Bool) async throws {
        self.isRichText = isRichText
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        let field = FyreSubtreeNode(
            id: 4,
            kind: .element,
            tagName: isRichText ? "TextEditor" : "TextField",
            attributes: isRichText ? ["rich": "true"] : [:],
            controlState: .text(value: "")
        )
        let root = FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [field])
        session.receiveCommit(RenderCommit(tabID: session.id, sequence: 1, ops: [.resetDocument(root: root)]))
        window = HostedWindow(Content(session: session, clock: clock), size: CGSize(width: 300, height: 200))
        await focus()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        let applied = session.store.lastSequence
        if let text = try step.optional("user_types", as: String.self) {
            // A field that is new on the page has to get the focus first.
            if editor == nil { await focus() }
            type(text)
        } else if let position = try step.optional("user_moves_cursor_to", as: Int.self) {
            editor?.setSelectedRange(NSRange(location: position, length: 0))
        } else if let phase = try step.optional("ime", as: String.self) {
            try compose(phase, step.string("text"))
        } else if step.has("receives") {
            sequence += 1
            let op = try step.object("receives").renderOp()
            session.receiveCommit(RenderCommit(tabID: session.id, sequence: sequence, ops: [op]))
        } else {
            let commit = try step.object("receives_commit").commit(tabID: session.id)
            session.receiveCommit(commit)
            sequence = session.store.lastSequence
        }
        await settle()

        let expected = try step.object("expected")
        let text = try expected.string("text")
        // A value that waits for a composed word shows a moment after it.
        #expect(await waitUntil(timeout: .seconds(5)) { self.text == text }, place)
        if let editor {
            let range = editor.selectedRange()
            #expect([range.location, range.location + range.length] == (try expected.get("selection_utf16")), place)
        }
        let edits = host.recordedInputs.compactMap { input -> UInt64? in
            if case .editControl(_, _, let revision, _) = input.event { revision } else { nil }
        }
        let sentRevision = edits.dropFirst(seenEdits).last
        let expectedRevision = try expected.optional("sent_edit_revision", as: NSNumber.self)?.uint64Value
        #expect(sentRevision == expectedRevision, place)
        seenEdits = edits.count

        if let result = try expected.optional("result", as: String.self) {
            #expect((session.store.lastSequence != applied) == (result == "applied"), place)
            let resyncRequests = try expected.int("resync_requests")
            #expect(host.resyncRequestCount == resyncRequests, place)
        }
    }

    var sentCompositions: [String] {
        host.recordedInputs.compactMap { input in
            if case .ime(4, let phase, let text) = input.event { "\(phase) \(text)" } else { nil }
        }
    }

    // MARK: The field on the screen

    private var field: NSView? {
        var views = [window.hosting as NSView]
        while let view = views.popLast() {
            if (view as? NSTextField)?.isEditable == true || view is NSTextView { return view }
            views += view.subviews
        }
        return nil
    }

    private var editor: NSTextView? {
        ((field as? NSTextField)?.currentEditor() ?? field) as? NSTextView
    }

    private var text: String? {
        editor?.string ?? (field as? NSTextField)?.stringValue
    }

    private func focus() async {
        #expect(await waitUntil { self.field != nil })
        let id: FyreNodeID = session.store.node(for: 4) == nil ? 9 : 4
        window.window.makeFirstResponder(field)
        // A key that comes earlier can get lost.
        #expect(await waitUntil { self.host.recordedInputs.contains { $0.event == .focus(nodeID: id) } })
        editor?.setSelectedRange(NSRange(location: text?.utf16.count ?? 0, length: 0))
        await settle()
    }

    // MARK: What the user does

    /// Adds what `text` has more than before, in one edit.
    private func type(_ text: String) {
        let new = text.dropFirst(self.text?.count ?? 0)
        if new.count == 1, let letter = new.first {
            window.press(KeyEquivalent(letter))
        } else {
            editor?.insertText(String(new), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    private func compose(_ phase: String, _ text: String) throws {
        let atTheCursor = NSRange(location: NSNotFound, length: 0)
        switch phase {
        case "start": break
        case "update":
            editor?.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: atTheCursor)
        case "end": editor?.insertText(text, replacementRange: atTheCursor)
        case "cancel": editor?.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: atTheCursor)
        default: throw Fixture.Problem.field("ime", in: phase)
        }
    }

    /// Waits until everything that has happened so far shows, and has reached the engine.
    private func settle() async {
        for _ in 0..<2 {
            clock.time += 1
            #expect(await waitUntil { self.clock.shownTime == self.clock.time })
        }
        let last = "settled \(clock.time)"
        session.dispatchCustomEvent(1, name: last)
        #expect(await waitUntil {
            self.host.recordedInputs.contains { $0.event == .customEvent(nodeID: 1, name: last, detailJSON: nil) }
        })
    }
}
#endif
