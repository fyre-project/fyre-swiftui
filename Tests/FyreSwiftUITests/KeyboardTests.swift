#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The page hears every key while it has the keyboard, and no other (client-spec 4.2, `key`).
@MainActor
@Suite("Keyboard", .oneAtATime)
struct KeyboardTests {
    @Test("The page hears a key once, before the control that has the focus uses it", arguments: [
        Page.textField, Page.textEditor,
    ], [false, true])
    func beforeTheControl(control: FyreNodeID, isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        await page.focus(control)
        page.press("a", kVK_ANSI_A)

        let inputs = await page.inputs().filter { if case .customEvent = $0 { false } else { true } }
        let edit = FyreInputEvent.editControl(
            nodeID: control, state: .text(value: "a", selectionStart: 1, selectionEnd: 1), editRevision: 1
        )
        #expect(inputs == [
            .focus(nodeID: control),
            .key(nodeID: control, key: "a", code: "KeyA", isDown: true, modifiers: []),
            edit,
            .key(nodeID: control, key: "a", code: "KeyA", isDown: false, modifiers: []),
        ])
        await page.close()
    }

    @Test("Without a focus, the page hears a key, too")
    func withoutFocus() async throws {
        let page = try await Page()
        page.press("\u{1b}", kVK_Escape)
        #expect(await page.keys() == [
            .key(nodeID: nil, key: "Escape", code: "Escape", isDown: true, modifiers: []),
            .key(nodeID: nil, key: "Escape", code: "Escape", isDown: false, modifiers: []),
        ])
        await page.close()
    }

    @Test("Keys have the names that they have in a browser", arguments: [
        (kVK_ANSI_C, "C", .shift, "C", "KeyC", .shift),
        (kVK_ANSI_C, "\u{3}", .control, "c", "KeyC", .control),
        (kVK_ANSI_C, "c", .command, "c", "KeyC", .command),
        (kVK_ANSI_E, "", .option, "Dead", "KeyE", .option),
        (kVK_ANSI_Slash, "é", [], "é", "Slash", []),
        (kVK_Space, " ", [], " ", "Space", []),
        (kVK_Return, "\r", [], "Enter", "Enter", []),
        (kVK_Tab, "\u{19}", .shift, "Tab", "Tab", .shift),
        (kVK_Delete, "\u{7f}", [], "Backspace", "Backspace", []),
        (kVK_ForwardDelete, "\u{f728}", .function, "Delete", "Delete", []),
        (kVK_LeftArrow, "\u{f702}", [.numericPad, .function], "ArrowLeft", "ArrowLeft", []),
        (kVK_UpArrow, "\u{f700}", [.numericPad, .function], "ArrowUp", "ArrowUp", []),
        (kVK_F12, "\u{f70f}", .function, "F12", "F12", []),
        (kVK_ANSI_Keypad7, "7", .numericPad, "7", "Numpad7", []),
        (kVK_ANSI_KeypadEnter, "\u{3}", .numericPad, "Enter", "NumpadEnter", []),
        (0x7F, "\u{f8ff}", [], "Unidentified", "", []),
    ] as [(Int, String, NSEvent.ModifierFlags, String, String, FyreKeyModifiers)])
    func names(
        keyCode: Int, typed: String, flags: NSEvent.ModifierFlags, key: String, code: String, modifiers: FyreKeyModifiers
    ) async throws {
        let page = try await Page()
        page.window.send(.keyDown, typing: typed, keyCode: keyCode, modifiers: flags)
        #expect(await page.keys() == [.key(nodeID: nil, key: key, code: code, isDown: true, modifiers: modifiers)])
        await page.close()
    }

    @Test("Shift and Command are keys, too, and a key that is held repeats")
    func modifierKeysAndRepeats() async throws {
        let page = try await Page()
        page.window.send(.flagsChanged, keyCode: kVK_Shift, modifiers: .shift)
        page.window.send(.flagsChanged, keyCode: kVK_RightShift, modifiers: .shift)
        page.window.send(.flagsChanged, keyCode: kVK_Shift, modifiers: .shift)
        page.window.send(.flagsChanged, keyCode: kVK_RightShift)
        page.window.send(.flagsChanged, keyCode: kVK_Command, modifiers: .command)
        page.window.send(.keyDown, typing: "x", keyCode: kVK_ANSI_X)
        page.window.send(.keyDown, typing: "x", keyCode: kVK_ANSI_X, isRepeat: true)
        #expect(await page.keys() == [
            .key(nodeID: nil, key: "Shift", code: "ShiftLeft", isDown: true, modifiers: .shift),
            .key(nodeID: nil, key: "Shift", code: "ShiftRight", isDown: true, modifiers: .shift),
            .key(nodeID: nil, key: "Shift", code: "ShiftLeft", isDown: false, modifiers: .shift),
            .key(nodeID: nil, key: "Shift", code: "ShiftRight", isDown: false, modifiers: []),
            .key(nodeID: nil, key: "Meta", code: "MetaLeft", isDown: true, modifiers: .command),
            .key(nodeID: nil, key: "x", code: "KeyX", isDown: true, modifiers: []),
            .key(nodeID: nil, key: "x", code: "KeyX", isDown: true, modifiers: .repeat),
        ])
        await page.close()
    }

    @Test("Nothing that goes into a secure field is a key for the page, also when the user lets go of it later", arguments: [
        false, true,
    ])
    func secureField(isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        await page.focus(Page.textField)
        page.window.send(.keyDown, typing: "\t", keyCode: kVK_Tab)
        await page.focus(Page.secureField)
        page.window.send(.keyUp, typing: "\t", keyCode: kVK_Tab)
        page.press("s", kVK_ANSI_S)
        page.window.send(.keyDown, typing: "t", keyCode: kVK_ANSI_T)
        await page.focus(Page.textField)
        page.window.send(.keyUp, typing: "t", keyCode: kVK_ANSI_T)

        #expect(await page.keys() == [
            .key(nodeID: Page.textField, key: "Tab", code: "Tab", isDown: true, modifiers: []),
            .key(nodeID: Page.secureField, key: "Tab", code: "Tab", isDown: false, modifiers: []),
        ])
        await page.close()
    }

    @Test("The page moves the focus from one text control to the next, and hears of words there", arguments: [false, true])
    func movesFocus(isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        for control in [Page.textField, Page.secureField, Page.textEditor] {
            page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: control)])
            #expect(await waitUntil { page.focusedControl == control })
            page.compose("か")
        }
        page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: nil)])
        #expect(await waitUntil { page.focusedControl == nil })
        await page.settle()

        let words = await page.inputs().filter { if case .ime = $0 { true } else { false } }
        #expect(words == [Page.textField, Page.textEditor].flatMap { control -> [FyreInputEvent] in
            [(.start, ""), (.update, "か"), (.end, "か")].map { .ime(nodeID: control, phase: $0, text: $1) }
        })
        await page.close()
    }

    @Test("The page hears when the user goes into a text control, and when the user leaves it", arguments: [false, true])
    func focusAndBlur(isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        for control in [Page.textField, Page.secureField, Page.textEditor] {
            await page.focus(control)
            page.window.window.makeFirstResponder(nil)
            #expect(await waitUntil { page.session.pendingFocusNodeID == nil })
        }
        let focused = await page.inputs().filter { if case .focus = $0 { true } else { false } }
        #expect(focused == [Page.textField, Page.secureField, Page.textEditor].flatMap { [.focus(nodeID: $0), .focus(nodeID: nil)] })
        await page.close()
    }

    @Test("The page can bring the user back to a text control, each time that the user has left it", arguments: [
        Page.secureField, nil,
    ], [false, true])
    func focusesAgain(next: FyreNodeID?, isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        for round in 1...3 {
            page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: Page.textField)])
            let isBack = await waitUntil { page.focusedControl == Page.textField }
            guard isBack else {
                // This happened once, on a busy Mac that was locked (#495).
                Issue.record("Round \(round): \(page.stateOfFocus). The page has heard of \(await page.focusMoves())")
                break
            }
            await page.focus(next)
            #expect(await page.focusMoves() == Array(repeating: next, count: round), "Round \(round)")
        }
        await page.close()
    }

    @Test("The page hears that the user has left a text control, however soon after the page has focused it", arguments: [
        false, true,
    ], [false, true])
    func userIsQuicker(goesToNext: Bool, isInToolbar: Bool) async throws {
        let page = try await Page(isInToolbar: isInToolbar)
        var moves: [FyreNodeID?] = []
        // The user is never where the page puts the focus next. Otherwise the control has it before the page has asked.
        for (control, following) in [
            (Page.textField, Page.secureField), (Page.textEditor, Page.textField), (Page.secureField, Page.textEditor),
        ] {
            let next = goesToNext ? following : nil
            for round in 1...2 {
                page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: control)])
                let hasLeft = await react(to: { page.focusedControl == control }, with: { page.go(to: next) })
                #expect(hasLeft)
                #expect(
                    await waitUntil { page.session.pendingFocusNodeID == next },
                    "\(control), round \(round): the page believes \(String(describing: page.session.pendingFocusNodeID))"
                )
                #expect(page.focusedControl == next)
                moves.append(next)
            }
            // The client looks a moment after its request whether the control has the keyboard.
            #expect(await staysTrue { page.focusedControl == next })
        }
        #expect(await page.focusMoves() == moves)
        await page.close()
    }

    /// As in SwiftUI, whoever moves the focus last decides where it is.
    @Test("A script can focus a text control again in the moment in which the user leaves it", arguments: [
        Page.textField, Page.secureField, Page.textEditor,
    ], [false, true])
    func focusesWhileUserLeaves(control: FyreNodeID, isBeforeUpdate: Bool) async throws {
        let page = try await Page()
        await page.focus(control)
        for next in [control == Page.textField ? Page.secureField : Page.textField, nil] {
            var hasLeft = false
            func userLeaves() {
                page.go(to: next)
                hasLeft = true
            }
            // What the script wants comes in the next turn of the main thread. If the user leaves in this one, SwiftUI has updated
            // the views by then. If the user also leaves in the next one, they hear of both at once.
            if isBeforeUpdate { Task { userLeaves() } }
            page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: control)])
            if !isBeforeUpdate { userLeaves() }
            let isBack = await waitUntil { hasLeft && page.focusedControl == control }
            #expect(isBack, "From \(control) to \(String(describing: next)): now it is in \(String(describing: page.focusedControl))")
            guard isBack else { break }
            await page.settle()
            #expect(page.focusedControl == control)
            #expect(page.session.pendingFocusNodeID == control)
        }
        // The page can hear where the user was in between, but not that no control has the focus.
        #expect(!(await page.focusMoves()).contains(nil))
        await page.close()
    }

    @Test("A script that focuses a text control again does not disturb a user who is selecting or composing there", arguments: [
        Page.textField, Page.textEditor,
    ])
    func focusesWhileUserTypes(control: FyreNodeID) async throws {
        let page = try await Page()
        await page.focus(control)
        let editor = try #require(page.window.window.firstResponder as? NSTextView)
        editor.insertText("hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        for isComposing in [false, true] {
            editor.setSelectedRange(NSRange(location: 1, length: isComposing ? 0 : 3))
            if isComposing { page.compose("か") }
            let text = editor.string, selection = editor.selectedRange()
            page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: control)])
            await page.settle()
            #expect(page.window.window.firstResponder === editor)
            #expect(editor.string == text)
            #expect(editor.selectedRange() == selection)
            #expect(editor.hasMarkedText() == isComposing)
        }
        #expect(await page.focusMoves() == [control])
        await page.close()
    }

    @Test("The page can take the focus away from a text control that the user has gone to")
    func takesFocusAway() async throws {
        let page = try await Page()
        await page.focus(Page.textField)
        page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: nil)])
        #expect(await waitUntil { page.focusedControl == nil })
        #expect(await page.focusMoves() == [Page.textField])
        await page.close()
    }

    @Test("The user stays in a text control, whatever happens to the one that the page has focused before")
    func userMovesOn() async throws {
        let page = try await Page()
        page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: Page.textField)])
        #expect(await waitUntil { page.focusedControl == Page.textField })
        await page.focus(Page.secureField)
        let changes: [(RenderOp, fields: Int)] = [
            (.setAttribute(nodeID: Page.textField, name: "hidden", value: ""), 3),
            (.removeAttribute(nodeID: Page.textField, name: "hidden"), 4),
            (.removeNode(nodeID: Page.textField), 3),
        ]
        for (change, count) in changes {
            page.host.emitOps(tabID: page.session.id, ops: [change])
            await page.waitForFields(count)
            await page.settle()
            #expect(page.isInSecureField)
        }
        #expect(await page.focusMoves() == [Page.secureField])
        await page.close()
    }

    @Test("In full screen, the toolbar has a window of its own, and the page still hears the keys and words in it")
    func toolbarInFullScreen() async throws {
        let page = try await Page(isInToolbar: true)
        let toolbar = try page.moveToolbar()
        toolbar.window.makeFirstResponder(page.fields(in: toolbar.hosting)[0])
        #expect(await waitUntil { page.session.pendingFocusNodeID == Page.textField })
        toolbar.send(.keyDown, typing: "a", keyCode: kVK_ANSI_A)
        page.compose("か", in: toolbar.window)
        let heard = await page.inputs().filter {
            switch $0 {
            case .key, .ime: true
            default: false
            }
        }
        #expect(heard == [
            .key(nodeID: Page.textField, key: "a", code: "KeyA", isDown: true, modifiers: []),
            .ime(nodeID: Page.textField, phase: .start, text: ""),
            .ime(nodeID: Page.textField, phase: .update, text: "か"),
        ])
        toolbar.close()
        await page.close()
    }

    @Test("The page does not hear what the user types in the app around it, whatever it focuses", arguments: [nil, Page.text])
    func appAroundThePage(focused: FyreNodeID?) async throws {
        let page = try await Page()
        page.focusFieldOfApp()
        page.host.emitOps(tabID: page.session.id, ops: [.setFocus(nodeID: focused)])
        #expect(await waitUntil { page.session.pendingFocusNodeID == focused })
        page.press("a", kVK_ANSI_A)
        #expect(await page.keys() == [])
        await page.close()
    }

    @Test("When the field with the focus goes, the page does not hear what the user types in the app next", arguments: [
        RenderOp.setAttribute(nodeID: Page.textField, name: "hidden", value: ""), .removeNode(nodeID: Page.textField),
    ])
    func fieldGoesAway(change: RenderOp) async throws {
        let page = try await Page()
        await page.focus(Page.textField)
        page.host.emitOps(tabID: page.session.id, ops: [change])
        await page.waitForFields(3)
        page.focusFieldOfApp()
        page.compose("か")
        page.press("a", kVK_ANSI_A)
        let heard = await page.inputs().filter {
            switch $0 {
            case .key, .ime: true
            default: false
            }
        }
        #expect(heard == [])
        await page.close()
    }

    @Test("While the next page is still on its way, the one on the screen hears nothing")
    func nextPageOnItsWay() async throws {
        let page = try await Page()
        // The page would only wait for a second.
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        page.session.sleep = { _ in for await _ in stream { break } }
        page.navigate(.committed, to: "home", index: 0)
        await page.focus(Page.textField)
        page.replace(with: "Next")
        await page.settle()
        page.press("a", kVK_ANSI_A)
        #expect(await page.keys() == [])

        page.navigate(.committed, to: "next", index: 1)
        #expect(await waitUntil { page.isShown("Next") })
        page.window.window.makeFirstResponder(nil)
        await page.settle()
        page.window.send(.keyDown, typing: "b", keyCode: kVK_ANSI_B)
        #expect(await page.keys() == [.key(nodeID: nil, key: "b", code: "KeyB", isDown: true, modifiers: [])])
        await page.close()
    }

    @Test("After a move to the next page, the engine hears nothing more of the field that had the focus", arguments: [
        false, true,
    ], [.push, nil] as [FyrePresentationHint?])
    func leavesFocusBehind(hasStack: Bool, hint: FyrePresentationHint?) async throws {
        let page = try await Page(hasStack: hasStack)
        page.navigate(.committed, to: "home", index: 0)
        await page.focus(Page.textField)
        page.replace(with: "Next")
        await page.settle()
        page.navigate(.committed, to: "next", index: 1, hint: hint)
        #expect(await waitUntil { page.isShown("Next") })
        await page.settle()

        let focused = await page.inputs().filter { if case .focus(.some) = $0 { true } else { false } }
        #expect(focused == [.focus(nodeID: Page.textField)])
        #expect(page.session.pendingFocusNodeID == nil)
        await page.close()
    }

    @Test("A field that had the focus before another page covered it has lost it when the user comes back")
    func comesBack() async throws {
        let page = try await Page(hasStack: true)
        page.navigate(.committed, to: "home", index: 0)
        await page.focus(Page.textField)
        page.navigate(.sameDocumentPush, to: "detail", index: 1)
        page.host.emitOps(tabID: page.session.id, ops: [.removeNode(nodeID: Page.root)])
        await page.waitForFields(1)

        page.navigate(.sameDocumentTraverse, to: "home", index: 0)
        page.host.emitOps(tabID: page.session.id, ops: [
            .insertSubtree(parentID: Page.stack, previousSiblingID: nil, node: Page.content),
        ])
        await page.waitForFields(4)
        page.focusFieldOfApp()
        page.press("a", kVK_ANSI_A)
        #expect(await page.keys() == [])
        await page.close()
    }

    @Test("Another window keeps its keys")
    func otherWindow() async throws {
        let page = try await Page()
        let other = HostedWindow(SwiftUI.Text("App"), size: CGSize(width: 100, height: 100))
        other.send(.keyDown, typing: "a", keyCode: kVK_ANSI_A)
        other.close()
        #expect(await page.keys() == [])
        await page.close()
    }

    @Test("The page does not hear of a word that the user composes in another window, or in a sheet of the app", arguments: [
        true, false,
    ])
    func wordElsewhere(isInSheet: Bool) async throws {
        let page = try await Page()
        await page.focus(Page.textField)
        let other = HostedWindow(SwiftUI.TextField("App", text: .constant("App")), size: CGSize(width: 100, height: 100))
        if isInSheet {
            await page.openSheetOfApp()
            let sheet: NSWindow = try #require(page.window.window.attachedSheet)
            page.compose("か", in: sheet)
        } else {
            other.window.selectNextKeyView(nil)
            page.compose("か", in: other.window)
        }
        other.close()
        let words = await page.inputs().filter { if case .ime = $0 { true } else { false } }
        #expect(words == [])
        await page.close()
    }

    @Test("A page that nobody sees hears nothing, also with a search field", arguments: Cover.allCases, [false, true])
    func coveredPage(cover: Cover, hasSearch: Bool) async throws {
        let page = try await Page(hasSearch: hasSearch)
        await page.hide(behind: cover)
        page.press("a", kVK_ANSI_A)
        #expect(await page.keys() == [])
        await page.close()
    }

    @Test("In a sheet of the page, the page hears the keys")
    func sheet() async throws {
        let page = try await Page()
        page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: Page.root, name: "open", value: "true")])
        #expect(await waitUntil { page.window.window.attachedSheet != nil })
        let sheet = try #require(page.window.window.attachedSheet)
        page.window.send(.keyDown, typing: "a", keyCode: kVK_ANSI_A, to: sheet)
        #expect(await page.keys() == [.key(nodeID: nil, key: "a", code: "KeyA", isDown: true, modifiers: [])])
        await page.close()
    }

    @Test("In a sheet that a navigation has opened, the page in it hears the keys, and those below it none")
    func sheetOfNavigation() async throws {
        let page = try await Page()
        page.navigate(.committed, to: "home", index: 0)
        page.replace(with: "Sheet")
        page.navigate(.committed, to: "sheet", index: 1, hint: .sheet)
        #expect(await waitUntil { page.window.window.attachedSheet != nil })
        let sheet = try #require(page.window.window.attachedSheet)
        page.window.send(.keyDown, typing: "a", keyCode: kVK_ANSI_A)
        page.window.send(.keyDown, typing: "b", keyCode: kVK_ANSI_B, to: sheet)
        #expect(await page.keys() == [.key(nodeID: nil, key: "b", code: "KeyB", isDown: true, modifiers: [])])
        #expect(page.session.window === page.window.window)

        page.replace(with: "Second sheet")
        page.navigate(.committed, to: "second", index: 2, hint: .sheet)
        #expect(await waitUntil { sheet.attachedSheet != nil })
        page.window.send(.keyDown, typing: "c", keyCode: kVK_ANSI_C, to: sheet)
        page.window.send(.keyDown, typing: "d", keyCode: kVK_ANSI_D, to: sheet.attachedSheet)
        #expect(await page.keys().last == .key(nodeID: nil, key: "d", code: "KeyD", isDown: true, modifiers: []))
        #expect(await page.keys().count == 2)
        await page.close()
    }

    @Test("In a popover of the app, the page puts the cursor into a field from the start, and into another one later")
    func popoverOfApp() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
            FyreSubtreeNode(id: 2, kind: .element, tagName: "VStack", children: [
                FyreSubtreeNode(id: 10, kind: .element, tagName: "TextField", controlState: .text(value: "first")),
                FyreSubtreeNode(
                    id: 11, kind: .element, tagName: "TextField", attributes: ["focus": "true", "style": "focused(attr(focus))"],
                    controlState: .text(value: "second")
                ),
            ]),
        ]))])
        #expect(await waitUntil { session.store.root != nil })
        let popover = Popover()
        let window = HostedWindow(PopoverOfApp(session: session, popover: popover), size: CGSize(width: 300, height: 300))
        #expect(await waitUntil { window.hasAppeared })
        popover.isOpen = true
        /// The text of the field that has the cursor.
        var text: String? { (window.window.childWindows?.first?.firstResponder as? NSTextView)?.string }
        #expect(await waitUntil { text == "second" })
        host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: 10)])
        #expect(await waitUntil { text == "first" })
        popover.isOpen = false
        #expect(await waitUntil { window.window.childWindows?.isEmpty != false })
        window.close()
        await engine.shutdown()
    }

    @Test("A script adds a field and puts the cursor into it at once")
    func newField() async throws {
        let page = try await Page()
        let field = FyreSubtreeNode(id: 30, kind: .element, tagName: "TextField", controlState: .text(value: "new"))
        page.host.emitOps(tabID: page.session.id, ops: [
            .insertSubtree(parentID: Page.root, previousSiblingID: Page.text, node: field), .setFocus(nodeID: field.id),
        ])
        #expect(await waitUntil { (page.window.window.firstResponder as? NSTextView)?.string == "new" })
        #expect(await waitUntil { page.session.pendingFocusNodeID == field.id })
        await page.close()
    }

    @Observable
    final class Popover {
        var isOpen = false
    }

    struct PopoverOfApp: View {
        let session: FyreTabSession
        let popover: Popover

        var body: some View {
            SwiftUI.Text("App").popover(isPresented: Bindable(popover).isOpen) {
                FyreView(session: session).frame(width: 200, height: 100)
            }
        }
    }

    enum Cover: CaseIterable {
        case nothing, screenOfApp, offlineScreen
    }
}

/// A page next to a text field of the app. The test plays the engine.
@MainActor
private final class Page {
    nonisolated static let root: FyreNodeID = 2
    nonisolated static let stack: FyreNodeID = 3
    nonisolated static let textField: FyreNodeID = 10
    nonisolated static let secureField: FyreNodeID = 11
    nonisolated static let textEditor: FyreNodeID = 12
    nonisolated static let text: FyreNodeID = 13

    @Observable
    final class App {
        var showsPage = true
        var path: [Int] = []
        var showsSheet = false
        var time = 0
        @ObservationIgnored var shownTime = 0
    }

    struct Content: View {
        let session: FyreTabSession
        let app: App
        let hasStack: Bool

        var body: some View {
            SwiftUI.VStack {
                if hasStack {
                    FyreView(session: session)
                } else if app.showsPage {
                    SwiftUI.NavigationStack(path: Bindable(app).path) {
                        FyreView(session: session)
                            .navigationDestination(for: Int.self) { _ in SwiftUI.Text("Screen") }
                    }
                }
                SwiftUI.TextField("App", text: .constant("App"))
            }
            .onChange(of: app.time) { app.shownTime = app.time }
            .sheet(isPresented: Bindable(app).showsSheet) { SwiftUI.TextField("App", text: .constant("App")).padding() }
        }
    }

    let host = ProgrammaticMockHost()
    let session: FyreTabSession
    let window: HostedWindow<Content>
    private let engine: FyreEngine
    private let app = App()
    private var questions = 0

    static var content: FyreSubtreeNode { content() }

    private static func content(isInToolbar: Bool = false, hasSearch: Bool = false) -> FyreSubtreeNode {
        func element(
            _ id: FyreNodeID, _ name: String, _ attributes: [String: String] = [:], _ children: [FyreSubtreeNode] = []
        ) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: name, attributes: attributes, children: children)
        }
        let controls = [(Self.textField, "TextField"), (Self.secureField, "SecureField"), (Self.textEditor, "TextEditor")].map {
            isInToolbar
                ? element($0 + 100, "ToolbarItem", ["template": "tools"], [element($0, $1, ["style": "frame(width: 80, height: 24)"])])
                : element($0, $1)
        }
        return element(
            Self.root, "VStack",
            ["style": "sheet(isPresented: attr(open), content: :more)" + (isInToolbar ? ".toolbar(content: tools)" : "")
                + (hasSearch ? ".searchable(text: attr(query))" : "")],
            controls + [
                element(Self.text, "Text", [:], [FyreSubtreeNode(id: 20, kind: .text, textValue: "Page")]),
                element(14, "Rectangle", ["template": "more", "style": "frame(width: 50, height: 50)"]),
            ]
        )
    }

    /// `hasStack` says whether the page is in a `<NavigationStack>`, and not in one of the app. `isInToolbar` says whether
    /// its text controls are in the toolbar of the window.
    init(hasStack: Bool = false, isInToolbar: Bool = false, hasSearch: Bool = false) async throws {
        let offline = "<Text template=\"disconnected\" presentation=\"replace\">Offline</Text>"
        engine = FyreEngine(host: host, lifecycleTemplateStore: FyreLifecycleTemplateStore(
            bundledTemplates: try FyreLifecycleTemplateSet(vml: offline, host: host, registry: .standard()), cacheDirectory: nil
        ))
        session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let content = Self.content(isInToolbar: isInToolbar, hasSearch: hasSearch)
        let stack = FyreSubtreeNode(id: Self.stack, kind: .element, tagName: "NavigationStack", children: [content])
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [hasStack ? stack : content])),
        ])
        // A narrow window has no place for all items of a toolbar.
        window = HostedWindow(
            Content(session: session, app: app, hasStack: hasStack), size: CGSize(width: isInToolbar ? 900 : 300, height: 300)
        )
        #expect(await waitUntil { self.fields.count == (hasSearch ? 5 : 4) }, "\(fields)")
        window.window.makeFirstResponder(nil)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// The text field, the secure field and the editor of the page, and the text field of the app.
    private var fields: [NSView] {
        // The toolbar is next to the content.
        fields(in: window.hosting.superview ?? window.hosting)
    }

    func fields(in view: NSView) -> [NSView] {
        var found: [NSView] = []
        var views = [view]
        while let view = views.popLast() {
            // A text field that has the focus borrows a text view, which is inside of it then.
            if let field = view as? NSTextField, field.isEditable {
                found.append(field)
            } else {
                if (view as? NSTextView)?.isEditable == true { found.append(view) }
                views += view.subviews
            }
        }
        func place(_ view: NSView) -> (CGFloat, CGFloat) {
            let frame = view.convert(view.bounds, to: nil)
            return (-frame.midY.rounded(), frame.minX)
        }
        return found.sorted { place($0) < place($1) }
    }

    /// The text control of the page that the user can type into now.
    var focusedControl: FyreNodeID? {
        let editor = window.window.firstResponder as? NSTextView
        // A text field borrows a text view, and is its delegate.
        let index = fields.prefix(3).firstIndex { $0 === editor || $0 === editor?.delegate }
        return index.map { Self.textField + FyreNodeID($0) }
    }

    /// Who has the keyboard, and what the client knows about it.
    var stateOfFocus: String {
        func name(_ nodeID: FyreNodeID?) -> String { nodeID.map { "element \($0)" } ?? "no element" }
        // All fields share one editor, and are its delegate.
        let responder: AnyObject? = window.window.firstResponder
        let owner: AnyObject? = (responder as? NSTextView)?.delegate ?? responder
        let command = session.store.focusRequest.map { "for \(name($0.nodeID)) \(session.store.awaitsFocus ? "still waits" : "is done")" } ?? "is gone"
        return """
        The keyboard is in \(name(focusedControl)), at \(owner.map { "\(type(of: $0))" } ?? "nothing"). \
        The client takes it to be in \(name(session.pendingFocusNodeID)), and the command of the page \(command)
        """
    }

    var isInSecureField: Bool { (window.window.firstResponder as? NSTextView)?.delegate is NSSecureTextField }

    /// The user goes to a text control, or leaves all of them.
    func go(to nodeID: FyreNodeID?) {
        window.window.makeFirstResponder(nodeID.map { fields[Int($0 - Self.textField)] })
    }

    /// The user goes there, and the page hears of it.
    func focus(_ nodeID: FyreNodeID?) async {
        go(to: nodeID)
        #expect(await waitUntil { self.session.pendingFocusNodeID == nodeID })
    }

    func focusFieldOfApp() {
        window.window.makeFirstResponder(fields.last)
    }

    func waitForFields(_ count: Int) async {
        #expect(await waitUntil { self.fields.count == count })
    }

    /// Puts the toolbar into a window of its own, as the system does in full screen.
    func moveToolbar() throws -> HostedWindow<SwiftUI.Color> {
        let item = window.window.toolbar?.items.lazy.compactMap(\.view).first
        let toolbar = sequence(first: try #require(item), next: \.superview).first { "\(type(of: $0))" == "NSToolbarView" }
        let other = HostedWindow(SwiftUI.Color.clear, size: CGSize(width: 900, height: 60))
        other.hosting.addSubview(try #require(toolbar))
        return other
    }

    func openSheetOfApp() async {
        app.showsSheet = true
        // The only field in it gets the focus at once.
        #expect(await waitUntil { self.window.window.attachedSheet?.firstResponder is NSTextView })
    }

    /// An input method composes a word in the control that has the focus in a window.
    func compose(_ text: String, in other: NSWindow? = nil) {
        let input = (other ?? window.window).firstResponder as? NSTextView
        #expect(input != nil)
        input?.setMarkedText(
            text,
            selectedRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    func press(_ text: String, _ keyCode: Int) {
        window.send(.keyDown, typing: text, keyCode: keyCode)
        window.send(.keyUp, typing: text, keyCode: keyCode)
    }

    func hide(behind cover: KeyboardTests.Cover) async {
        switch cover {
        case .nothing:
            app.showsPage = false
            #expect(await waitUntil { self.fields.count == 1 })
        case .screenOfApp:
            app.path = [1]
            #expect(await waitUntil { self.isShown("Screen") && !self.isShown("Page") })
        case .offlineScreen:
            host.emitConnectionState(tabID: session.id, state: .disconnected(reason: nil))
            #expect(await waitUntil { self.isShown("Offline") })
        }
    }

    /// The engine says where the user is now.
    func navigate(_ kind: FyreNavigationKind, to key: String, index: Int, hint: FyrePresentationHint? = .push) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id,
            kind: kind,
            url: URL(string: "https://fyre.local/\(key)")!,
            entryIndex: index,
            entryKey: key,
            presentationHint: hint
        ))
    }

    /// The engine sends another page, but does not say yet where the user is.
    func replace(with text: String) {
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 101, kind: .document, children: [
            FyreSubtreeNode(id: 102, kind: .element, tagName: "Text", children: [
                FyreSubtreeNode(id: 103, kind: .text, textValue: text),
            ]),
        ]))])
    }

    /// Waits until everything that has happened so far shows.
    func settle() async {
        for _ in 0..<2 {
            app.time += 1
            #expect(await waitUntil { self.app.shownTime == self.app.time })
        }
    }

    func isShown(_ text: String) -> Bool {
        window.accessibilityElements.flatMap(\.all).contains { $0.value == text }
    }

    // MARK: What the page hears

    func keys() async -> [FyreInputEvent] {
        await inputs().filter { if case .key = $0 { true } else { false } }
    }

    /// Which elements have got the focus, or `nil` for none.
    func focusMoves() async -> [FyreNodeID?] {
        await inputs().compactMap { if case .focus(let nodeID) = $0 { .some(nodeID) } else { nil } }
    }

    /// Everything until now.
    func inputs() async -> [FyreInputEvent] {
        questions += 1
        let last = FyreInputEvent.customEvent(nodeID: Self.root, name: "last \(questions)", detailJSON: nil)
        session.dispatchCustomEvent(Self.root, name: "last \(questions)")
        #expect(await waitUntil { self.host.recordedInputs.contains { $0.event == last } })
        return host.recordedInputs.map(\.event).prefix { $0 != last }
    }
}
#endif
