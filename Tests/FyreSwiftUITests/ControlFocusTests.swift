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

    @Test("The user turns the keyboard navigation of the Mac on and off, and with the next key, buttons can have the focus or not", arguments: [
        false, true,
    ])
    func keyboardNavigation(isOnAtStart: Bool) async throws {
        PageKeyboard.navigationInTest = isOnAtStart
        defer { PageKeyboard.navigationInTest = nil }
        // A tab knows it before it has a window. Otherwise, a page would build its buttons twice when it opens.
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let hasNavigation = try await engine.openTab().buttonsTakeFocus
        #expect(hasNavigation == isOnAtStart)
        await engine.shutdown()

        let registry = FyreElementRegistry.standard()
        // A button as an app can draw it. This one can have the focus on every Mac.
        registry.registerView("Button", descriptor: FyreElementDescriptor(defaultAriaRole: "button")) { _ in
            SwiftUI.DatePicker("", selection: .constant(.now))
        }
        let page = try await Page("<VStack><Button id='button' /></VStack>", registry: registry)
        for isOn in [isOnAtStart, !isOnAtStart, isOnAtStart] {
            PageKeyboard.navigationInTest = isOn
            page.window.send(.keyDown, typing: "\u{1b}", keyCode: kVK_Escape)
            // Right after the key, as with Tab.
            page.userGoes(to: page.window.view(NSDatePicker.self))
            #expect(page.responder is NSDatePicker)
            if isOn {
                #expect(await waitUntil { page.focused == "button" })
                page.focus(nil)
                #expect(await waitUntil { !(page.responder is NSDatePicker) })
                page.focus("button")
                #expect(await waitUntil { page.responder is NSDatePicker })
            }
            page.window.layout()
            page.userGoes(to: nil)
            #expect(await waitUntil { page.focused == nil })
        }
        #expect(await page.moves() == (isOnAtStart ? ["button", nil, "button", nil] : ["button", nil]))
        await page.close()
    }

    @Test("A script gives a control the focus for the first time, and its view stays. So a press goes on, for example", arguments: [
        "Button", "Link", "NavigationLink", "Toggle",
    ])
    func keepsView(control: String) async throws {
        // The view of AppKit in it would be another one if SwiftUI had built the control again.
        let page = try await Page("<\(control) id='control'><DatePicker value='2026-12-24T18:30' /></\(control)>")
        #expect(await waitUntil { page.window.view(NSDatePicker.self) != nil })
        let view = try #require(page.window.view(NSDatePicker.self))
        page.focus("control")
        #expect(await waitUntil { page.focused == "control" })
        #expect(await page.moves() == [])
        #expect(page.window.view(NSDatePicker.self) === view)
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
