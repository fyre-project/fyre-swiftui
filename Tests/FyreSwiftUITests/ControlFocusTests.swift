#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The focus of controls that take no text (client-spec 10.4).
///
/// Without "Keyboard navigation" in the settings of the Mac, a button cannot have it. A date picker always can.
@MainActor
@Suite("Focus of controls", .oneAtATime)
struct ControlFocusTests {
    @Test("A script moves the focus from a field to other controls, and the page hears where the user goes there")
    func otherControls() async throws {
        let page = try await Page("""
        <VStack><TextField id="field" /><DatePicker id="date" value="2026-12-24T18:30" /><Button id="button">Save</Button></VStack>
        """)
        func isInField() -> Bool { page.responder is NSTextView }

        // SwiftUI alone puts the cursor into the first field if it cannot give the focus to a button.
        page.focus("button")
        #expect(await waitUntil { page.focused == "button" })
        page.focus("field")
        #expect(await waitUntil { isInField() })
        page.focus("date")
        #expect(await waitUntil { page.responder is NSDatePicker })
        // Now the user leaves the date, comes back to it, and goes on to the field.
        page.userGoes(to: nil)
        #expect(await waitUntil { page.focused == nil })
        page.userGoes(to: page.window.view(NSDatePicker.self))
        #expect(await waitUntil { page.focused == "date" })
        page.userGoes(to: page.window.view(NSTextField.self))
        #expect(await waitUntil { page.focused == "field" })
        page.focus("button")
        #expect(await waitUntil { page.focused == "button" && !isInField() })
        #expect(await page.moves() == [nil, "date", "field"])
        #expect(!isInField())
        await page.close()
    }
}

/// A page with a few controls. The test plays the engine.
@MainActor
private final class Page {
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private var questions = 0

    init(_ vml: String, registry: FyreElementRegistry = .standard()) async throws {
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        let session = session, window = window
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// Calls `focus()` of an element as a script does, or `blur()`.
    func focus(_ name: String?) {
        let node = name.flatMap { name in session.store.root?.nodesOfPage.values.first { $0.explicitID == name } }
        #expect(node?.explicitID == name)
        host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: node?.id)])
    }

    private func name(_ id: FyreNodeID?) -> String? { id.flatMap(session.store.node(for:))?.explicitID }

    /// The element that has the focus, as far as the page knows.
    var focused: String? { name(session.pendingFocusNodeID) }

    /// The view that really has it.
    var responder: NSResponder? { window.window.firstResponder }

    func userGoes(to view: NSView?) { window.window.makeFirstResponder(view) }

    /// Where the user has gone, as the page has heard it until now.
    func moves() async -> [String?] {
        window.layout()
        questions += 1
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last \(questions)", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last \(questions)")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.compactMap { if case .focus(let id) = $0.event { .some(name(id)) } else { nil } }
    }
}
#endif
