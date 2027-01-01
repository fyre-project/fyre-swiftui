#if os(macOS)
import AppKit
import AuthenticationServices
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The table "What Each User Action Sends" of the client spec, done on the real controls.
@MainActor
@Suite("What each user action sends", .oneAtATime)
struct UserActionTests {

    // MARK: Buttons

    @Test("A click, a shortcut and VoiceOver activate a button", arguments: ["click", "shortcut", "VoiceOver"])
    func activatesButton(way: String) async throws {
        let page = try await Page(element("Button", style: "keyboardShortcut(.defaultAction)", text: "Go"))
        switch way {
        case "click": try await page.click()
        case "shortcut": page.window.pressShortcut(.return)
        default:
            let button = page.window.accessibilityElements.flatMap(\.all).first { $0.role == "AXButton" }
            #expect(try #require(button).press())
        }
        #expect(await page.messages(until: ["activate"]) == ["activate"])
        await page.close()
    }

    @Test("A button hears its shortcut only with the keys that the page names")
    func shortcutWithModifiers() async throws {
        let page = try await Page(element("Button", style: #"keyboardShortcut("s", modifiers: [.command, .option])"#, text: "Go"))
        page.window.pressShortcut("s")
        page.window.pressShortcut("s", modifiers: .command)
        page.window.pressShortcut("d", modifiers: [.command, .option])
        #expect(await page.messages(until: []) == [])
        page.window.pressShortcut("s", modifiers: [.command, .option])
        #expect(await page.messages(until: ["activate"]) == ["activate"])
        await page.close()
    }

    // MARK: Text

    @Test("Leaving a field whose text has changed ends the edit", arguments: ["TextField", "SecureField", "TextEditor"])
    func leavesAfterTyping(control: String) async throws {
        let page = try await Page(element(control))
        await page.focus()
        await page.type("ab")
        page.leave()
        let expected = ["focus 10", "a", "ab", "ab final", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("Leaving a field whose text is the same ends no edit", arguments: ["TextField", "SecureField", "TextEditor"])
    func leavesUnchanged(control: String) async throws {
        let page = try await Page(element(control))
        await page.focus()
        page.leave()
        #expect(await page.messages(until: ["focus 10", "blur"]) == ["focus 10", "blur"])

        await page.focus()
        await page.type("a")
        await page.press(.delete)
        page.leave()
        let expected = ["focus 10", "blur", "focus 10", "a", "", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("Return ends the edit and submits", arguments: ["TextField", "SecureField"])
    func submits(control: String) async throws {
        let page = try await Page(element(control))
        await page.focus()
        await page.type("a")
        await page.press(.return)
        let expected = ["focus 10", "a", "a final", "submit 10 user"]
        #expect(await page.messages(until: expected) == expected)

        // The text has not changed since, so there is nothing more to end.
        await page.press(.return)
        page.leave()
        let all = expected + ["submit 10 user", "blur"]
        #expect(await page.messages(until: all) == all)
        await page.close()
    }

    @Test(
        "With `onSubmit`, the page hears one `submit`, and then the event of the modifier",
        arguments: ["TextField", "SecureField"],
        [10, 2] as [FyreNodeID]
    )
    func submitsOnceWithModifier(control: String, listener: FyreNodeID) async throws {
        let style = "onSubmit(action: saved)"
        let page = try await Page(
            element(control, style: listener == Page.controlID ? style : ""),
            rootStyle: listener == Page.rootID ? style : ""
        )
        await page.focus()
        await page.type("a")
        await page.press(.return)
        let expected = ["focus 10", "a", "a final", "submit 10 user", "saved \(listener) user"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("Return presses the default button, unless an `onSubmit` is around the field", arguments: [
        "TextField", "SecureField",
    ], [true, false])
    func pressesDefaultButton(control: String, hasModifier: Bool) async throws {
        let button = element("Button", id: 20, style: "keyboardShortcut(.defaultAction)", text: "Send")
        let page = try await Page(element(control), button, rootStyle: hasModifier ? "onSubmit(action: saved)" : "")
        await page.focus()
        await page.type("a")
        page.window.send(.keyDown, typing: "\r", keyCode: 36)
        // Never both, or a form would be sent twice.
        let expected = ["focus 10", "a", "a final"] + (hasModifier ? ["submit 10 user", "saved 2 user"] : ["activate"])
        #expect(await page.messages(until: expected) == expected)
        await page.close()

        let log = Log()
        let field = SwiftUI.TextField("Name", text: .constant("a"))
        let app = HostedWindow(
            SwiftUI.VStack {
                if hasModifier { field.onSubmit { log.entries.append("submit") } } else { field }
                SwiftUI.Button("Send") { log.entries.append("click") }.keyboardShortcut(.defaultAction)
            },
            size: CGSize(width: 200, height: 100)
        )
        #expect(app.window.makeFirstResponder(app.view(NSTextField.self)))
        app.send(.keyDown, typing: "\r", keyCode: 36)
        #expect(await waitUntilStill { log.entries.isEmpty ? nil : log.entries } == [hasModifier ? "submit" : "click"])
        app.close()
    }

    @MainActor
    private final class Log {
        var entries: [String] = []
    }

    @Test("A field with a format ends its edit on Return")
    func submitsNumber() async throws {
        let page = try await Page(element("TextField", attributes: ["format": "number"]))
        await page.focus()
        await page.type("12")
        await page.press(.return)
        page.leave()
        let expected = ["focus 10", "1", "12", "12 final", "submit 10 user", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("The edit of one field ends before the next one has the focus")
    func movesBetweenFields() async throws {
        let page = try await Page(element("TextField"), element("TextField", id: 11))
        await page.focus()
        await page.type("a")
        #expect(await page.window.click(11, in: page.session))
        let expected = ["focus 10", "a", "a final", "focus 11"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("A text that the page sets by itself is not the user's to end")
    func leavesPageText() async throws {
        let page = try await Page(element("TextField"))
        await page.focus()
        await page.type("a")
        page.host.emitOps(tabID: page.session.id, ops: [
            .setControlState(nodeID: Page.controlID, state: .text(value: "page"), acknowledgedEditRevision: 0)
        ])
        await page.settle()
        page.leave()
        let expected = ["focus 10", "a", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    // MARK: Pressing something else

    /// In a browser, a click takes the focus from the field. Here the user stays in it.
    @Test("Before the user presses something else, the edit of the field ends, and they can go on typing", arguments: [
        "button", "shortcut", "VoiceOver", "link", "toggle", "stepper", "picker", "slider", "sign in", "tap", "tap around the field",
    ])
    func pressesSomethingElse(target: String) async throws {
        let id: FyreNodeID = 20
        let (other, heard) = switch target {
        case "button", "VoiceOver": (element("Button", id: id, text: "Send"), "activate")
        case "shortcut": (element("Button", id: id, style: "keyboardShortcut(.defaultAction)", text: "Send"), "activate")
        case "link": (element("NavigationLink", id: id, attributes: ["value": "orders"], text: "Orders"), "activate")
        case "toggle": (element("Toggle", id: id, text: "On"), "true final")
        case "stepper": (element("Stepper", id: id, state: number(1), text: "Count"), "2.0 final")
        case "picker": (picker(id: id), "two final")
        case "slider": (slider(at: 0, id: id), "100.0 final")
        case "sign in": (element("SignInWithAppleButton", id: id), "failure 20")
        case "tap": (element("Text", id: id, style: "onTapGesture(perform: tapped)", text: "Tap"), "tapped 20 user")
        default: (element("Text", id: id, text: "Tap"), "tapped 2 user")
        }
        let isAround = target == "tap around the field"
        let page = try await Page(element("TextField"), other, rootStyle: isAround ? "onTapGesture(perform: tapped)" : "")
        await page.focus()
        await page.type("a")
        switch target {
        case "shortcut": page.window.pressShortcut(.return)
        case "VoiceOver", "toggle":
            let role = target == "toggle" ? "AXCheckBox" : "AXButton"
            #expect(page.window.accessibilityElements.flatMap(\.all).first { $0.role == role }?.press() == true)
        case "stepper":
            let stepper = try #require(page.view(NSStepper.self))
            stepper.doubleValue += stepper.increment
            stepper.sendAction(stepper.action, to: stepper.target)
        case "picker":
            let segments = try #require(page.view(NSSegmentedControl.self))
            segments.selectedSegment = 1
            segments.sendAction(segments.action, to: segments.target)
        case "slider": try await page.drag(id, from: 0.99, to: [])
        default: #expect(await page.window.click(id, in: page.session))
        }
        await page.type("b")
        page.leave()
        let expected = ["focus 10", "a", "a final", heard, "ab", "ab final", "blur"]
        // A slider also says where the thumb is before it is let go.
        let messages = await page.messages { $0.last == "blur" }.filter { Double($0) == nil }
        #expect(messages == expected)
        await page.close()
    }

    @Test("The edit of a field in a sheet ends before the page hears that the user has closed it")
    func closesSheet() async throws {
        let page = try await Page(element(
            "VStack", attributes: ["open": "true"], style: "sheet(isPresented: attr(open), content: :content)",
            children: [element("TextField", id: 20, attributes: ["template": "content"], style: "frame(width: 200)")]
        ))
        func field() -> NSTextField? { Page.view(NSTextField.self, in: page.window.window.sheets.first?.contentView) }
        #expect(await waitUntil { field() != nil })
        let sheet = try #require(page.window.window.sheets.first)
        sheet.makeFirstResponder(field())
        #expect(await waitUntil { page.session.pendingFocusNodeID == 20 })
        (sheet.firstResponder as? NSTextView)?.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        await page.settle()
        sheet.cancelOperation(nil)
        let messages = await page.messages { $0.contains("dismiss 10 user") }.filter { $0 != "blur" }
        #expect(messages == ["focus 20", "a", "a final", "dismiss 10 user"])
        await page.close()
    }

    @Test("A link ends the edit of the field, also one that leads out of the app", arguments: ["NavigationLink", "Link", "Text"])
    func followsLink(tag: String) async throws {
        let address = "https://other.example/"
        let link = tag == "Text"
            ? element(tag, id: 20, attributes: ["markdown": "[Other](\(address))"])
            : element(tag, id: 20, attributes: ["destination": address], text: "Other")
        let log = Log()
        let openURL = OpenURLAction { url in
            log.entries.append(url.absoluteString)
            return .handled
        }
        let page = try await Page(element("TextField"), link, openURL: openURL)
        await page.focus()
        await page.type("a")
        if tag == "Text" {
            let text = try #require(page.session.store.node(for: 20))
            _ = TextView.openMarkdownLink(try #require(URL(string: address)), in: text, session: page.session, openURL: openURL)
        } else {
            let button = page.window.accessibilityElements.flatMap(\.all).first { ["AXButton", "AXLink"].contains($0.role) }
            #expect(button?.press() == true)
        }
        // Only the engine follows a link. One in Markdown has no element.
        let expected = ["focus 10", "a", "a final"] + (tag == "Text" ? [] : ["activate"])
        #expect(await page.messages(until: expected) == expected)
        #expect(log.entries == (tag == "Text" ? [address] : []))
        await page.close()
    }

    /// No key takes the focus from the field, not even in a browser.
    @Test("A key that the page listens for ends no edit", arguments: [
        "onKeyPress(.return, action: pressed)", "onKeyPress(.return, phases: .down, action: pressed)",
        "onKeyPress(keys: [.return], action: pressed)",
    ])
    func listensForKey(style: String) async throws {
        let page = try await Page(element("TextField"), rootStyle: style)
        await page.focus()
        await page.type("a")
        await page.press(.return)
        await page.type("b")
        page.leave()
        let expected = ["focus 10", "a", "pressed 2 user", "ab", "ab final", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    @Test("A word that an input method composes goes on when the user presses a button", arguments: ["TextField", "TextEditor"])
    func pressesInTheMiddleOfAWord(control: String) async throws {
        let page = try await Page(element(control), element("Button", id: 20, text: "Send"))
        await page.focus()
        let editor = try #require(page.window.window.firstResponder as? NSTextView)
        let atTheCursor = NSRange(location: NSNotFound, length: 0)
        func compose(_ word: String) async {
            editor.setMarkedText(word, selectedRange: NSRange(location: word.utf16.count, length: 0), replacementRange: atTheCursor)
            await page.settle()
        }
        await compose("に")
        #expect(await page.window.click(20, in: page.session))
        await page.settle()
        #expect(editor.hasMarkedText() && editor.string == "に")
        // The page has the word as the user sees it.
        await compose("にほ")
        editor.insertText("日本", replacementRange: atTheCursor)
        await page.settle()
        page.leave()
        let expected = ["focus 10", "に", "に final", "activate", "にほ", "日本", "日本 final", "blur"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    // MARK: Other controls

    @Test("A slider ends its edit when the thumb is let go")
    func movesSlider() async throws {
        let page = try await Page(slider(at: 0))
        if #available(macOS 27, *) {
            try await page.drag(from: 0.02, to: [0.5, 1])
        } else {
            // There, a slider follows the real pointer, which no test can move. So this only clicks.
            try await page.drag(from: 0.99, to: [])
        }
        let messages = await page.messages { $0.contains { $0.hasSuffix("final") } }
        #expect(messages.count >= 2, "\(messages)")
        #expect(messages.filter { $0.hasSuffix("final") } == ["100.0 final"], "\(messages)")
        #expect(messages.last == "100.0 final", "\(messages)")
        await page.close()
    }

    @Test("A slider that is let go where it was ends no edit")
    func holdsSlider() async throws {
        let page = try await Page(slider(at: 50))
        try await page.drag(from: 0.5, to: [0.5])
        let messages = await page.messages { _ in true }
        #expect(!messages.contains { $0.hasSuffix("final") }, "\(messages)")
        await page.close()
    }

    @Test("A toggle ends its edit at once")
    func switchesToggle() async throws {
        let page = try await Page(element("Toggle", text: "On"))
        let box = page.window.accessibilityElements.flatMap(\.all).first { $0.role == "AXCheckBox" }
        #expect(try #require(box).press())
        #expect(await page.messages(until: ["true final"]) == ["true final"])
        await page.close()
    }

    @Test("A stepper ends its edit at once")
    func stepsStepper() async throws {
        let page = try await Page(element("Stepper", state: number(1), text: "Count"))
        let stepper = try #require(page.view(NSStepper.self))
        stepper.doubleValue += stepper.increment
        stepper.sendAction(stepper.action, to: stepper.target)
        #expect(await page.messages(until: ["2.0 final"]) == ["2.0 final"])
        await page.close()
    }

    @Test("The user can also write the value of a stepper with a format, as in SwiftUI")
    func writesInStepper() async throws {
        let page = try await Page(element("Stepper", attributes: ["format": "percent"], state: number(0.5), text: "Volume"))
        page.window.write(0.75.formatted(.percent), in: 0)
        let messages = await page.messages { $0.contains("0.75 final") }
        #expect(messages.filter { $0.hasSuffix("final") } == ["0.75 final"], "\(messages)")
        await page.close()
    }

    @Test("Two quick steps of a stepper are two steps")
    func stepsTwice() async throws {
        let page = try await Page(element("Stepper", state: number(1), text: "Count"))
        let stepper = try #require(page.view(NSStepper.self))
        for _ in 1...2 {
            stepper.doubleValue += stepper.increment
            stepper.sendAction(stepper.action, to: stepper.target)
        }
        let messages = await page.messages { $0.filter { $0.hasSuffix("final") }.count == 2 }
        #expect(messages.filter { $0.hasSuffix("final") } == ["2.0 final", "3.0 final"])
        await page.close()
    }

    @Test("Picking a row of a picker or a tab ends the edit", arguments: ["Picker", "TabView"])
    func picks(control: String) async throws {
        let page = try await Page(control == "Picker" ? picker() : tabs())
        let segments = try #require(page.view(NSSegmentedControl.self))
        segments.selectedSegment = 1
        segments.sendAction(segments.action, to: segments.target)
        #expect(await page.messages(until: ["two final"]) == ["two final"])
        await page.close()
    }

    @Test("Picking a date ends the edit")
    func picksDate() async throws {
        let page = try await Page(element(
            "DatePicker", attributes: ["displayedComponents": "date"], state: .date(iso8601: "2026-01-02T12:00:00Z")
        ))
        let picker = try #require(page.view(NSDatePicker.self))
        picker.dateValue += 86_400
        picker.sendAction(picker.action, to: picker.target)
        let messages = await page.messages { !$0.isEmpty }
        #expect(messages.count == 1 && messages[0].hasSuffix("final"), "\(messages)")
        await page.close()
    }

    @Test("Picking a color ends the edit")
    func picksColor() async throws {
        let page = try await Page(element("ColorPicker", state: .color(cssValue: "#000000"), text: "Color"))
        let well = try #require(page.view(NSColorWell.self))
        well.color = .red
        well.sendAction(well.action, to: well.target)
        let messages = await page.messages { !$0.isEmpty }
        #expect(!messages.isEmpty && messages.allSatisfy { $0.hasSuffix("final") }, "\(messages)")
        await page.close()
    }

    @Test("Picking a row of a list or a table ends the edit", arguments: ["List", "Table"])
    func picksRow(container: String) async throws {
        let rows = ["one", "two"].enumerated().map { index, tag in
            let text = element("Text", id: FyreNodeID(20 + 4 * index), attributes: ["tag": tag], text: tag)
            return container == "List" ? text : element("TableRow", id: FyreNodeID(22 + 4 * index), attributes: ["tag": tag], children: [text])
        }
        let column = container == "List" ? [] : [element("TableColumn", id: 40, attributes: ["title": "Name"])]
        let page = try await Page(element(container, attributes: ["selection": ""], children: column + rows))
        let table = try #require(page.view(NSTableView.self))
        table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(await page.messages(until: ["two final"]) == ["two final"])
        await page.close()
    }

    @Test("Opening a disclosure group ends the edit")
    func opensDisclosureGroup() async throws {
        let page = try await Page(element("DisclosureGroup", children: [
            element("Text", id: 20, attributes: ["template": "label"], text: "More"),
            element("Text", id: 22, text: "Hidden"),
        ]))
        let triangle = page.window.accessibilityElements.flatMap(\.all).first { $0.role == "AXDisclosureTriangle" }
        #expect(try #require(triangle).press())
        #expect(await page.messages(until: ["true final"]) == ["true final"])
        await page.close()
    }

    @Test("A link without an address is only a click")
    func followsValue() async throws {
        let page = try await Page(element("NavigationLink", attributes: ["value": "orders"], text: "Orders"))
        try await page.click()
        #expect(await page.messages(until: ["activate"]) == ["activate"])
        await page.close()
    }

    // MARK: Closing

    @Test("Closing what a modifier has opened is from the user", arguments: ["sheet", "popover"])
    func closes(layer: String) async throws {
        let page = try await Page(element(
            "VStack",
            attributes: ["open": "true"],
            style: "\(layer)(isPresented: attr(open), content: :content)",
            children: [element("Text", id: 20, attributes: ["template": "content"], text: "Inside")]
        ))
        let main = page.window.window
        func opened() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && ($0.sheetParent === main || $0.parent === main) }
        }
        #expect(await waitUntil { opened() != nil })
        opened()?.cancelOperation(nil)
        #expect(await page.messages(until: ["dismiss 10 user"]) == ["dismiss 10 user"])
        await page.close()
    }

    @Test("Answering an alert or a dialog closes it for the user", arguments: ["alert", "confirmationDialog"])
    func closesDialog(layer: String) async throws {
        let page = try await Page(element(
            "VStack",
            attributes: ["open": "true"],
            style: "\(layer)(\"Title\", isPresented: attr(open), actions: :actions)",
            children: [element("Button", id: 20, attributes: ["template": "actions"], text: "Fine")]
        ))
        func button() -> NSButton? {
            NSApp.windows.lazy.filter(\.isVisible).compactMap { Page.button("Fine", in: $0) }.first
        }
        #expect(await waitUntil { button() != nil })
        button()?.performClick(nil)
        let messages = await page.messages { $0.count >= 2 }
        #expect(messages.sorted() == ["activate", "dismiss 10 user"])
        await page.close()
    }

    @Test("Closing the search field is from the user")
    func closesSearch() async throws {
        let page = try await Page(element(
            "NavigationStack",
            children: [element("VStack", id: 20, attributes: ["q": ""], style: "searchable(text: attr(q))")]
        ), width: Page.widthForSearch)
        #expect(await waitUntil { page.view(NSSearchField.self) != nil })
        let field = try #require(page.view(NSSearchField.self))
        page.window.window.makeFirstResponder(field)
        await page.type("a")
        await page.press(.escape)
        await page.settle()
        page.leave()
        let messages = await page.messages { $0.contains("dismiss 20 user") }
        #expect(messages.filter { $0.hasPrefix("dismiss") } == ["dismiss 20 user"], "\(messages)")
        await page.close()
    }

    @Test("Return in the search field submits")
    func submitsSearch() async throws {
        let page = try await Page(element("NavigationStack", children: [
            element("VStack", id: 20, attributes: ["q": ""], style: "searchable(text: attr(q)).onSubmit(of: .search, action: searched)")
        ]), width: Page.widthForSearch)
        #expect(await waitUntil { page.view(NSSearchField.self) != nil })
        page.window.window.makeFirstResponder(page.view(NSSearchField.self))
        await page.type("a")
        await page.press(.return)
        let expected = ["input 20 user", "searched 20 user"]
        #expect(await page.messages(until: expected) == expected)
        await page.close()
    }

    // MARK: Events from modifiers

    @Test("An event that the user has not caused says so", arguments: [
        "onAppear(perform: seen)",
        "task(action: seen)",
        "onChange(of: value, initial: true, perform: seen)",
        "onGeometryChange(for: .size, action: seen)",
    ])
    func comesFromThePage(style: String) async throws {
        let page = try await Page(element("Text", style: style, text: "Page"))
        #expect(await page.messages(until: ["seen 10"]) == ["seen 10"])
        await page.close()
    }

    @Test("An event that the user has caused says so")
    func comesFromTheUser() async throws {
        let page = try await Page(element("Text", style: "onTapGesture(perform: tapped)", text: "Tap"))
        try await page.click()
        #expect(await page.messages(until: ["tapped 10 user"]) == ["tapped 10 user"])
        await page.close()
    }

    @Test("After the newest value of a geometry modifier, no older one goes out")
    func valuesInOrder() async throws {
        var send: (@MainActor (String, [String: Double]) -> Void)?
        let page = try await Page(element("Sender")) { registry in
            registry.registerView("Sender") { _ in GeometrySender { send = $0 } }
        }
        #expect(await waitUntil { send != nil })
        for width in [1.0, 2] { send?("seen", ["width": width]) }
        // The second value starts to wait. Its time is up long before this thread goes on.
        for _ in 0..<10 { await Task.yield() }
        func sendAfterWork() {
            // Not a wait: nothing else may run here.
            // swiftlint:disable:next fixed_wait
            Thread.sleep(forTimeInterval: 0.05)
            send?("seen", ["width": 3])
        }
        sendAfterWork()
        _ = await page.messages { $0.count >= 2 }
        let values = page.details(of: "seen")
        #expect(values.last == #"{"width":3}"#, "\(values)")
        await page.close()
    }

    // MARK: Input from the keyboard and the scroll view

    @Test("The page hears when an element scrolls into view and out of it, and not as from the user")
    func scrollsIntoView() async throws {
        let page = try await Page(element("ScrollView", style: "frame(height: 100)", children: [
            element("VStack", id: 20, children: [
                element("Rectangle", id: 22, style: "frame(height: 300)"),
                element("Text", id: 24, style: "onScrollVisibilityChange(shown)", text: "Row"),
            ]),
        ]))
        let scrollView = try #require(page.view(NSScrollView.self))
        for (offset, visible) in [(CGFloat(220), true), (0, false)] {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            let detail = #"{"visible":\#(visible)}"#
            #expect(await waitUntil { page.details(of: "shown").last == detail }, "\(page.details(of: "shown"))")
        }
        let messages = await page.messages { !$0.isEmpty }
        #expect(messages.allSatisfy { $0 == "shown 24" }, "\(messages)")
        await page.close()
    }

    /// SwiftUI only reports modifier keys to an app that is in front, so this hands it the report.
    @Test("A change of the modifier keys is from the user, the first report of them is not")
    func reportsModifierKeys() {
        let pressed = OnModifierKeysChangedModifier.report(old: .shift, new: [.option, .shift])
        #expect(pressed.detail == ["old": ["shift"], "new": ["shift", "option"]])
        #expect(pressed.isFromUser)
        let first = OnModifierKeysChangedModifier.report(old: [], new: [])
        #expect(first.detail == ["old": [], "new": []])
        #expect(!first.isFromUser)
    }

    @Test("An arrow key sends the direction of a move command")
    func moves() async throws {
        let page = try await Page(element("Text", style: "focusable().onMoveCommand(perform: moved)", text: "Move"))
        try await page.click()
        await page.settle()
        for key in [KeyEquivalent.upArrow, .downArrow, .leftArrow, .rightArrow] {
            await page.press(key)
        }
        let expected = Array(repeating: "moved 10 user", count: 4)
        #expect(await page.messages(until: expected) == expected)
        #expect(page.details(of: "moved") == ["up", "down", "left", "right"].map { #"{"direction":"\#($0)"}"# })
        await page.close()
    }

    // MARK: - Elements

    private func element(
        _ tag: String,
        id: FyreNodeID = Page.controlID,
        attributes: [String: String] = [:],
        state: FyreControlState = .none,
        style: String = "",
        text: String? = nil,
        children: [FyreSubtreeNode] = []
    ) -> FyreSubtreeNode {
        var attributes = attributes
        if !style.isEmpty { attributes["style"] = style }
        let content = text.map { [FyreSubtreeNode(id: id + 1, kind: .text, textValue: $0)] } ?? children
        return FyreSubtreeNode(
            id: id, kind: .element, tagName: tag, attributes: attributes, controlState: state, children: content
        )
    }

    private func number(_ value: Double) -> FyreControlState {
        .numeric(value: value, min: nil, max: nil, step: nil)
    }

    private func slider(at value: Double, id: FyreNodeID = Page.controlID) -> FyreSubtreeNode {
        element("Slider", id: id, state: .numeric(value: value, min: 0, max: 100, step: nil), style: "frame(width: 200)")
    }

    private func picker(id: FyreNodeID = Page.controlID) -> FyreSubtreeNode {
        element("Picker", id: id, state: .selection(values: ["one"]), style: "pickerStyle(.segmented)", children: [
            element("Text", id: 30, attributes: ["tag": "one"], text: "One"),
            element("Text", id: 32, attributes: ["tag": "two"], text: "Two"),
        ])
    }

    private func tabs() -> FyreSubtreeNode {
        element("TabView", state: .selection(values: ["one"]), children: ["one", "two"].enumerated().map { index, tag in
            element("Tab", id: FyreNodeID(20 + 2 * index), attributes: ["value": tag, "title": tag], text: tag)
        })
    }
}

/// Hands out what the modifiers for geometry send their events with.
private struct GeometrySender: View {
    let onReady: (@escaping @MainActor (String, [String: Double]) -> Void) -> Void

    private var events = ThrottledEventSender()

    init(onReady: @escaping (@escaping @MainActor (String, [String: Double]) -> Void) -> Void) {
        self.onReady = onReady
    }

    var body: some View {
        let send = events.send
        let nodeID = events.nodeID ?? 0
        SwiftUI.Color.clear.onAppear {
            onReady { name, detail in send(name, ThrottledEventSender.Report(nodeID: nodeID, detail: detail)) }
        }
    }
}

/// A page with some elements in a stack, in a window, and what its engine hears.
@MainActor
private final class Page {
    static let rootID: FyreNodeID = 2
    static let controlID: FyreNodeID = 10
    private static let markerID: FyreNodeID = 90

    let host = ProgrammaticMockHost()
    let session: FyreTabSession
    let window: HostedWindow<AnyView>
    private let engine: FyreEngine
    private var changes = 0

    /// In a narrower window, a search field can be only an icon. It grows when the user goes there, and loses keys until then.
    static let widthForSearch: CGFloat = 700

    /// An ordinary button in place of the one of Apple. The user cancels at once.
    private static let appleSignIn = AppleSignIn { _, onRequest, onCompletion in
        AnyView(SwiftUI.Button("Sign in") {
            onRequest(ASAuthorizationAppleIDProvider().createRequest())
            onCompletion(.failure(ASAuthorizationError(.canceled)))
        })
    }

    init(
        _ elements: FyreSubtreeNode..., rootStyle: String = "", width: CGFloat = 400,
        openURL: OpenURLAction = OpenURLAction { _ in .handled }, register: (FyreElementRegistry) -> Void = { _ in }
    ) async throws {
        let registry = FyreElementRegistry.standard()
        register(registry)
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let marker = FyreSubtreeNode(id: Self.markerID, kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: Self.markerID + 1, kind: .text, textValue: "0")
        ])
        let root = FyreSubtreeNode(
            id: Self.rootID,
            kind: .element,
            tagName: "VStack",
            attributes: ["style": rootStyle],
            children: elements + [marker]
        )
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [root]))
        ])
        window = HostedWindow(
            AnyView(
                FyreView(session: session).allowsWindowActivationEvents()
                    .environment(\.openURL, openURL).environment(\.appleSignIn, Self.appleSignIn)
            ),
            size: CGSize(width: width, height: 400)
        )
        let session = session, window = window
        #expect(await waitUntil { window.hasAppeared && session.geometry.layoutBox(for: Self.markerID) != nil })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// The first view of this type, also in the toolbar.
    func view<View: NSView>(_ type: View.Type) -> View? { Self.view(type, in: window.window.contentView?.superview ?? window.hosting) }

    static func view<View: NSView>(_ type: View.Type, in view: NSView?) -> View? {
        var views = [view].compactMap(\.self)
        while !views.isEmpty {
            let view = views.removeFirst()
            if let view = view as? View { return view }
            views += view.subviews
        }
        return nil
    }

    static func button(_ title: String, in window: NSWindow) -> NSButton? {
        var views = [window.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let button = view as? NSButton, button.title == title { return button }
            views += view.subviews
        }
        return nil
    }

    // MARK: What the user does

    func click() async throws {
        #expect(await window.click(Self.controlID, in: session))
    }

    /// Presses the mouse on a slider, moves it and lets it go. The places are fractions of its width.
    func drag(_ id: FyreNodeID = Page.controlID, from start: CGFloat, to places: [CGFloat]) async throws {
        let box = try #require(await waitUntilStill { self.session.geometry.layoutBox(for: id) })
        let titleBarHeight = window.window.frame.height - window.window.contentLayoutRect.height
        let top = window.hosting.bounds.height + titleBarHeight - session.originInWindow.y
        let points = ([start] + places).map {
            NSPoint(x: session.originInWindow.x + box.x + box.width * $0, y: top - box.y - box.height / 2)
        }
        window.drag(from: points[0], along: Array(points[1...]))
        await settle()
    }

    private func field(_ id: FyreNodeID) -> NSView? {
        var views = [window.hosting as NSView]
        var fields: [NSView] = []
        while let view = views.popLast() {
            if view is NSTextField || view is NSTextView { fields.append(view) }
            views += view.subviews
        }
        // Text controls are stacked in the order of their numbers.
        fields.sort { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        let index = Int(id - Self.controlID)
        return fields.indices.contains(index) ? fields[index] : nil
    }

    func focus(_ id: FyreNodeID = Page.controlID) async {
        #expect(await waitUntil { self.field(id) != nil })
        window.window.makeFirstResponder(field(id))
        #expect(await waitUntil { self.session.pendingFocusNodeID == id })
        await settle()
    }

    func leave() {
        window.window.makeFirstResponder(nil)
    }

    func press(_ key: KeyEquivalent) async {
        window.press(key)
        await settle()
    }

    func type(_ text: String) async {
        for character in text { await press(KeyEquivalent(character)) }
    }

    // MARK: What the engine hears

    func details(of name: String) -> [String] {
        host.recordedInputs.compactMap { input in
            guard case .customEvent(_, name, let detail, _) = input.event else { return nil }
            return detail
        }
    }

    /// Waits until everything that has happened so far shows.
    func settle() async {
        for _ in 0..<2 {
            changes += 1
            let text = "\(changes)"
            host.emitOps(tabID: session.id, ops: [.setText(nodeID: Self.markerID + 1, text: text)])
            #expect(await waitUntil { self.session.geometry.renderedText(for: Self.markerID) == text })
        }
    }

    /// What the engine has heard, once `isComplete` holds and nothing more follows.
    func messages(_ isComplete: @MainActor ([String]) -> Bool) async -> [String] {
        _ = await waitUntil(timeout: .seconds(5)) { isComplete(self.heard) }
        await settle()
        let last = FyreInputEvent.customEvent(nodeID: Self.markerID, name: "last", detailJSON: nil)
        let count = host.recordedInputs.filter { $0.event == last }.count
        session.dispatchCustomEvent(Self.markerID, name: "last")
        #expect(await waitUntil { self.host.recordedInputs.filter { $0.event == last }.count > count })
        return heard
    }

    func messages(until expected: [String]) async -> [String] {
        await messages { $0.count >= expected.count }
    }

    private var heard: [String] {
        host.recordedInputs.compactMap { input in
            switch input.event {
            case .activate: "activate"
            case let .editControl(_, state, _, isFinal, _): Self.value(of: state) + (isFinal ? " final" : "")
            case let .focus(nodeID): nodeID.map { "focus \($0)" } ?? "blur"
            case let .customEvent(nodeID, name, _, isFromUser):
                // `TypingTests` has the selection. On a Mac, Return selects the text, too.
                ["last", "selectionchange"].contains(name) ? nil : "\(name) \(nodeID)" + (isFromUser ? " user" : "")
            default: nil
            }
        }
    }

    private static func value(of state: FyreControlState) -> String {
        switch state {
        case let .text(value, _, _): value
        case let .numeric(value, _, _, _): "\(value)"
        case let .checked(value): "\(value)"
        case let .selection(values): values.joined(separator: ",")
        case let .date(value): value
        case let .multiDate(values): values.joined(separator: ",")
        case let .color(value): value
        case let .files(ids): ids.joined(separator: ",")
        case let .json(value): value
        case .none: "none"
        }
    }
}
#endif
