#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// The manifest names the events that a page can hear from each element. So this uses each one as a user does.
@MainActor
@Suite("Events of elements", .oneAtATime)
struct ElementEventTests {
    nonisolated static let pages = [
        "Button": "<Button>A</Button>",
        "HelpLink": "<HelpLink />",
        "NavigationLink": "<NavigationLink value='a'>A</NavigationLink>",
        "Toggle": "<Toggle>A</Toggle>",
        "DisclosureGroup": "<DisclosureGroup><Text template='label'>A</Text><Text>B</Text></DisclosureGroup>",
        "Section": """
        <List style="listStyle(.sidebar)">
            <Section isExpanded="true"><Text template="header">A</Text><Text>B</Text></Section>
        </List>
        """,
        "Stepper": "<Stepper>A</Stepper>",
        "Slider": "<Slider>A</Slider>",
        "Picker": "<Picker style='pickerStyle(.segmented)'><Text>A</Text><Text>B</Text></Picker>",
        "TabView": "<TabView selection='a'><Tab value='a' title='A'/><Tab value='b' title='B'/></TabView>",
        "DatePicker": "<DatePicker>A</DatePicker>",
        "ColorPicker": "<ColorPicker>A</ColorPicker>",
        "List": "<List selection=''><Text id='a'>A</Text><Text id='b'>B</Text></List>",
        "Table": "<Table selection=''><TableColumn title='A'/><TableRow id='a'><Text>A</Text></TableRow></Table>",
        "TextField": "<TextField>A</TextField>",
        "SecureField": "<SecureField>A</SecureField>",
        "TextEditor": "<TextEditor />",
    ]

    @Test("A page hears exactly the events that the manifest names", arguments: pages.keys.sorted())
    func events(element: String) async throws {
        let page = try await ControlPage(try #require(Self.pages[element]), element: element)
        try await use(element, on: page)
        var named = Set(FyreDialectManifest.standard.elements.first { $0.tagName == element }?.dispatchedEvents ?? [])
        // Without "Keyboard navigation" in the settings of a Mac, most controls cannot have the focus.
        if try await !takesFocus(element, on: page) { named.subtract(["focus", "blur"]) }
        #expect(await waitUntil { Self.events(in: page).isSuperset(of: named) })
        // What comes after these would also be here.
        page.session.dispatchCustomEvent(page.node.id, name: "last")
        #expect(await waitUntil { Self.events(in: page).contains("last") })
        #expect(Self.events(in: page) == named.union(["last"]))
        await page.close()
    }

    /// Goes to a control that can have the focus on every Mac, and leaves it again. Says whether it is one, or a text field.
    private func takesFocus(_ element: String, on page: ControlPage) async throws -> Bool {
        let view: NSView? = switch element {
        case "DatePicker": page.view(NSDatePicker.self)
        case "List", "Table": page.view(NSTableView.self)
        default: nil
        }
        guard let view else { return page.node.isTextField }
        #expect(page.window.window.makeFirstResponder(view))
        #expect(await waitUntil { page.session.pendingFocusNodeID == page.node.id })
        page.window.window.makeFirstResponder(nil)
        #expect(await waitUntil { page.session.pendingFocusNodeID == nil })
        return true
    }

    @Test("Every control and every link can have the focus, and nothing else")
    func elementsWithFocus() {
        let elements = FyreDialectManifest.standard.elements.filter { !Set($0.dispatchedEvents).isDisjoint(with: ["focus", "blur"]) }
        #expect(elements.map(\.tagName) == [
            "Button", "ColorPicker", "DatePicker", "HelpLink", "Link", "List", "Menu", "NavigationLink", "PasteButton", "PhotosPicker",
            "Picker", "RenameButton", "SecureField", "SettingsLink", "ShareLink", "SignInWithAppleButton", "Slider", "Stepper", "Table",
            "TextEditor", "TextField", "Toggle",
        ])
        #expect(elements.allSatisfy { Set($0.dispatchedEvents).isSuperset(of: ["focus", "blur"]) })
    }

    @Test("Other elements have no events, or tests of their own")
    func otherElements() {
        let others = FyreDialectManifest.standard.elements.filter { !$0.dispatchedEvents.isEmpty && Self.pages[$0.tagName] == nil }
        #expect(others.map { "\($0.tagName): \($0.dispatchedEvents.joined(separator: ", "))" } == [
            "Box: click", "Cone: click", "Cylinder: click", "FontFace: load, error", "Link: focus, blur", "Menu: focus, blur",
            "NavigationSplitView: change", "PasteButton: paste, focus, blur", "PhotosPicker: input, change, focus, blur",
            "RenameButton: focus, blur", "SettingsLink: focus, blur", "ShareLink: focus, blur",
            "SignInWithAppleButton: success, failure, focus, blur", "Sphere: click", "Text3D: click",
        ])
    }

    /// Does everything with a control that a user can do.
    private func use(_ element: String, on page: ControlPage) async throws {
        let window = page.window
        switch element {
        case "Button", "HelpLink", "NavigationLink", "Toggle", "DisclosureGroup":
            let roles = ["Toggle": "AXCheckBox", "DisclosureGroup": "AXDisclosureTriangle"]
            let part = window.accessibilityElements.flatMap(\.all).first { $0.role == roles[element, default: "AXButton"] }
            let isPressed = try #require(part).press()
            // The button of a `HelpLink` answers false for a press that it takes.
            #expect(isPressed || element == "HelpLink")
        case "Section":
            let outline = try #require(page.view(NSOutlineView.self))
            outline.collapseItem(outline.item(atRow: 0))
        case "TabView":
            let tabs = window.toolbarAccessibilityElements.flatMap(\.all)
            _ = try #require(tabs.first { $0.label == "B" }, "\(tabs)").press()
        case "Slider":
            let slider = window.accessibilityElements.flatMap(\.all).first { $0.role == "AXSlider" }
            try #require(slider).increment()
        case "Stepper": try page.use(NSStepper.self) { $0.doubleValue += 1 }
        case "Picker": try page.use(NSSegmentedControl.self) { $0.selectedSegment = 1 }
        case "DatePicker": try page.use(NSDatePicker.self) { $0.dateValue += 86_400 }
        case "ColorPicker": try page.use(NSColorWell.self) { $0.color = .red }
        case "List", "Table": try #require(page.view(NSTableView.self)).selectRowIndexes([0], byExtendingSelection: false)
        default:
            let editor = try await page.edit()
            if element != "SecureField" {
                editor.setMarkedText(
                    "に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                #expect(await waitUntil { page.node.typedText == "に" })
            }
            editor.insertText("ab", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(await waitUntil { page.node.typedText == "ab" })
            for key in [KeyEquivalent.leftArrow, .return] {
                window.press(key)
                window.layout()
                await Task.yield()
            }
            window.window.makeFirstResponder(nil)
        }
    }

    /// What the page hears for these messages (client-spec 4.2).
    private static func events(in page: ControlPage) -> Set<String> {
        var events: Set<String> = []
        var value = FyreControlState.none
        for input in page.heard {
            switch input {
            case .activate: events.insert("click")
            case let .editControl(_, state, _, isFinal, _):
                if state != value { events.insert("input") }
                value = state
                if isFinal { events.insert("change") }
            case .ime(_, let phase, _):
                let names: [FyreIMEPhase: String] = [.start: "compositionstart", .update: "compositionupdate"]
                events.insert(names[phase, default: "compositionend"])
            case .focus(let nodeID): events.insert(nodeID == nil ? "blur" : "focus")
            case .customEvent(_, let name, _, _): events.insert(name)
            // Every element that has the focus hears a key.
            // The page hears nothing of what a view says about its value.
            case .key, .hover, .setValidity: break
            }
        }
        return events
    }
}
#endif
