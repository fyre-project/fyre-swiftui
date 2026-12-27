#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// The next page comes in place of the last one, unless the developer asks for a push (#314). What is on both of them stays on the
/// screen, but nothing that the user has done with it.
@MainActor
@Suite("Pages that come in place", .oneAtATime)
struct InPlaceTests {
    /// A list to choose from, next to a page with a search field and some texts.
    private func mail(_ name: String, search: String = "", around: String = "") -> TestTab.Markup {
        let folders = (0..<60).map { "<Text>Folder \($0)</Text>" }.joined()
        let lines = (0..<60).map { "<Text style='frame(height: 30)'>\(name), line \($0)</Text>" }.joined()
        return .plain("""
        <VStack>
            <TextField name="search" value="\(search)" />
            <HStack>
                <ScrollView style="frame(width: 100)"><VStack>\(folders)</VStack></ScrollView>
                <ScrollView><VStack>\(lines)</VStack></ScrollView>
            </HStack>\(around)
        </VStack>
        """)
    }

    // MARK: - What Stays

    @Test("A sidebar, and a field with the keyboard, stay as they are, and the page begins at its start")
    func whatStays() async throws {
        let tab = try await TestTab(mail("One"))
        func views() throws -> (side: NSScrollView, page: NSScrollView) {
            let scrollViews = tab.scrollViews.sorted { $0.frame.width < $1.frame.width }
            return (try #require(scrollViews.first), try #require(scrollViews.last))
        }
        let before = try views()
        let field = try #require(tab.window.all(NSTextField.self).first)
        tab.window.window.makeFirstResponder(field)
        let jumps = tab.scroll(before.side, to: 200)
        _ = tab.scroll(before.page, to: 300)
        await tab.settle()

        try tab.show(mail("Two", search: "tea"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") && field.stringValue == "tea" })
        await tab.settle()
        let after = try views()
        #expect(after.side === before.side && after.side.contentView.bounds.minY == 200)
        #expect(jumps.positions.isEmpty)
        #expect(after.page.contentView.bounds.minY == 0)
        #expect(field.currentEditor() != nil)
        // The next page hears that its field has the keyboard.
        let node = try #require(tab.node { $0.tagName == "TextField" })
        #expect(await waitUntil { tab.host.recordedInputs.contains { $0.event == .focus(nodeID: node.id) } })
        #expect(tab.session.navigation.path.isEmpty)
        await tab.close()
    }

    private func order(_ name: String) -> TestTab.Markup {
        .plain("""
        <VStack>
            <List id="list" selection="" style="frame(height: 100)"><Text id="a">Tea</Text><Text id="b">Milk</Text></List>
            <DatePicker id="date" value="2026-12-24T18:30">Date</DatePicker><Text>\(name)</Text>
        </VStack>
        """)
    }

    /// A browser gives a new page no focus. So `autofocus` still counts on this one.
    @Test("A list that has the focus keeps it, and the next page hears that right before the user selects a row")
    func listWithFocus() async throws {
        let tab = try await TestTab(order("One"))
        let table = try #require(tab.window.all(NSTableView.self).first)
        tab.window.window.makeFirstResponder(table)
        #expect(await waitUntil { tab.session.pendingFocusNodeID != nil })
        try tab.show(order("Two"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(tab.window.window.firstResponder === table && tab.session.pendingFocusNodeID == nil)

        let list = try #require(tab.node { $0.tagName == "List" })
        func heard() -> [String] {
            tab.host.recordedInputs.compactMap { input in
                switch input.event {
                case .focus(let nodeID) where nodeID == list.id: "focus"
                case .editControl(let nodeID, _, _, _, _) where nodeID == list.id: "input"
                default: nil
                }
            }
        }
        table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(await waitUntil { heard().count >= 2 })
        #expect(heard() == ["focus", "input"])
        await tab.close()
    }

    @Test("A control that is on both pages gets a new view, and then nothing has the focus, as in a browser")
    func controlWithFocus() async throws {
        let tab = try await TestTab(order("One"))
        let picker = try #require(tab.window.all(NSDatePicker.self).first)
        tab.window.window.makeFirstResponder(picker)
        #expect(await waitUntil { tab.session.pendingFocusNodeID != nil })
        try tab.show(order("Two"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(tab.window.all(NSDatePicker.self).first !== picker)
        #expect(!(tab.window.window.firstResponder is NSDatePicker) && tab.session.pendingFocusNodeID == nil)
        let moves = tab.host.recordedInputs.filter { if case .focus = $0.event { true } else { false } }
        #expect(moves.count == 1)
        await tab.close()
    }

    @Test("When the user comes back, the page is where it was, and the sidebar stays")
    func comesBack() async throws {
        let tab = try await TestTab(mail("One"))
        try tab.show(mail("Two"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        let side = try #require(tab.scrollViews.min { $0.frame.width < $1.frame.width })
        let jumps = tab.scroll(side, to: 200)

        // The engine says for both where they were on that page.
        let page = try tab.parse(mail("One").text)
        let scrollViews = page.all("ScrollView").map(\.id)
        tab.send([.resetDocument(root: page)] + scrollViews.map { .scrollTo(nodeID: $0, x: 0, y: 400) })
        tab.event(.committed, key: "home", index: 0)
        #expect(await waitUntil { tab.shows("home") })
        #expect(await waitUntil { tab.scrollViews.max { $0.frame.width < $1.frame.width }?.contentView.bounds.minY == 400 })
        await tab.settle()
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A page in which nothing has changed stays where it is", arguments: [false, true])
    func unchangedPage(isChanged: Bool) async throws {
        let tab = try await TestTab(mail("One"))
        func main() -> NSScrollView? { tab.scrollViews.max { $0.frame.width < $1.frame.width } }
        _ = tab.scroll(try #require(main()), to: 300)
        try tab.show(mail(isChanged ? "Two" : "One", around: "<Text>Saved</Text>"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(main()?.contentView.bounds.minY == (isChanged ? 0 : 300))
        await tab.close()
    }

    @Test("While the user types in a page, its scroll view stays where the field is")
    func typingInPage() async throws {
        func page(_ name: String) -> TestTab.Markup {
            let lines = (0..<30).map { "<Text style='frame(height: 30)'>\(name), line \($0)</Text>" }.joined()
            return .plain("<ScrollView><VStack>\(lines)<TextField name='note' />\(lines)</VStack></ScrollView>")
        }
        let tab = try await TestTab(page("One"))
        let scrollView = try #require(tab.scrollViews.first)
        _ = tab.scroll(scrollView, to: 700)
        let field = try #require(tab.window.all(NSTextField.self).first)
        tab.window.window.makeFirstResponder(field)
        await tab.settle()
        let position = scrollView.contentView.bounds.minY
        #expect(position > 0)

        try tab.show(page("Two"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(tab.scrollViews == [scrollView] && scrollView.contentView.bounds.minY == position)
        #expect(field.currentEditor() != nil)
        await tab.close()
    }

    @Test("While the user types in the search field of a page, what is below begins at its start", arguments: ["List", "Form", "ScrollView"])
    func typingInSearchField(container: String) async throws {
        func page(_ name: String) -> TestTab.Markup {
            let lines = (0..<100).map { "<Text>\(name) \($0)</Text>" }.joined()
            let rows = container == "ScrollView" ? "<VStack>\(lines)</VStack>" : "<Section>\(lines)</Section>"
            let form = container == "Form" ? ".formStyle(.grouped)" : ""
            return .stack("<\(container) query='tea' style='searchable(text: attr(query))\(form)'>\(rows)</\(container)>")
        }
        let tab = try await TestTab(page("One"))
        func field() -> NSSearchField? { tab.window.all(NSSearchField.self, in: tab.window.window.contentView?.superview).first }
        #expect(await waitUntil { field() != nil })
        let search = try #require(field())
        let scrollView = try #require(tab.scrollViews.first)
        let start = scrollView.contentView.bounds.minY
        _ = tab.scroll(scrollView, to: 700)
        tab.window.window.makeFirstResponder(search)
        await tab.settle()

        try tab.show(page("Two"), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        #expect(await waitUntil { tab.scrollViews.first.map { abs($0.contentView.bounds.minY - start) < 25 } == true })
        await tab.settle()
        #expect(field() === search && search.currentEditor() != nil)
        await tab.close()
    }

    /// On an iPhone, it could stand a whole pixel too high.
    @Test("A page stands exactly where it would stand without the last one", arguments: [
        "<List><Text>Text</Text></List>", "<VStack><Text>Text</Text><TextField name='text' /></VStack>",
        "<HStack><VStack><TextField name='text' /></VStack><Text>Text</Text></HStack>", "<VStack><Text>Text</Text></VStack>",
    ])
    func exactPlace(last: String) async throws {
        let page = TestTab.Markup.plain("<HStack><VStack style='frame(height: 100.1)'><Text>Text</Text></VStack></HStack>")
        func top(in tab: TestTab) async throws -> Double {
            let stack = try #require(tab.node { $0.tagName == "VStack" })
            tab.host.emitMeasurement(tabID: tab.session.id, mode: .once)
            #expect(await waitUntil { tab.session.geometry.layoutBox(for: stack.id) != nil })
            return try #require(tab.session.geometry.layoutBox(for: stack.id)).y
        }
        let fresh = try await TestTab(page)
        let expected = try await top(in: fresh)
        // Otherwise, this could not show the difference.
        #expect(expected * 2 != (expected * 2).rounded())
        await fresh.close()

        let tab = try await TestTab(.plain(last))
        try tab.show(page, key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(try await top(in: tab) == expected)
        await tab.close()
    }

    // MARK: - Sheets and Tabs

    @Test("On a sheet, the next page comes on the sheet, and closing it leaves both")
    func onSheet() async throws {
        let tab = try await TestTab(.stack("<Text>Start</Text>"))
        try tab.show(.plain("<Text>One</Text>"), key: "one", index: 1, hint: .sheet)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 && tab.shows("one") })
        await tab.settle()
        let sheet = try #require(tab.window.window.sheets.first)
        try tab.show(.plain("<Text>Two</Text>"), key: "two", index: 2, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect(tab.window.window.sheets == [sheet])

        sheet.cancelOperation(nil)
        #expect(await waitUntil { !tab.host.recordedNavigations.isEmpty })
        #expect(tab.host.recordedNavigations.map(\.action) == [
            .returnToEntry(key: "home", url: URL(string: "https://fyre.local/home")!, left: ["two", "one"]),
        ])
        await tab.close()
    }

    /// A page with two tabs, each with a stack.
    private func tabs(_ inbox: String) -> TestTab.Markup {
        .plain("""
        <TabView id="tabs">
            <Tab title="Inbox" value="inbox"><NavigationStack id="inbox"><Text style='navigationTitle("\(inbox)")'>\(inbox)</Text></NavigationStack></Tab>
            <Tab title="Sound" value="sound"><NavigationStack id="sound"><Text>Sound</Text></NavigationStack></Tab>
        </TabView>
        """)
    }

    @Test("In the stack of a tab, the next page comes in this stack, and one without tabs takes their place until the user comes back", arguments: [
        ("Ben", 2, ["ben", "ada"]), ("Ada", 1, ["ada"]),
    ])
    func inTab(last: String, index: Int, left: [String]) async throws {
        let tab = try await TestTab(tabs("Mail"))
        let stack = try #require(tab.node { $0.explicitID == "inbox" }).viewID
        func shown() -> [String?] { (tab.session.navigation.innerStack(stack)?.path ?? []).map(\.entryKey) }
        func isOnScreen(_ text: String) -> Bool {
            tab.window.accessibilityElements.flatMap(\.all).contains { $0.value == text || $0.label == text }
        }
        try tab.show(tabs("Ada"), key: "ada", index: 1)
        #expect(await waitUntil { tab.shows("ada") && isOnScreen("Ada") })
        try tab.show(tabs("Ben"), key: "ben", index: 2, hint: nil)
        #expect(await waitUntil { tab.shows("ben") && isOnScreen("Ben") })
        #expect(shown() == ["ben"])

        try tab.show(.plain("<Text>Log in</Text>"), key: "login", index: 3, hint: nil)
        #expect(await waitUntil { tab.shows("login") && isOnScreen("Log in") && !isOnScreen("Ben") })
        #expect(shown().isEmpty && tab.session.navigation.path.isEmpty && tab.window.backItem == nil)

        try tab.show(tabs(last), key: last.lowercased(), index: index, hint: nil)
        #expect(await waitUntil { tab.shows(last.lowercased()) && isOnScreen(last) })
        #expect(shown() == [last.lowercased()])
        // The button leaves all that this native page has shown up to here.
        try await tab.window.pressBack()
        #expect(await waitUntil { !tab.host.recordedNavigations.isEmpty })
        #expect(tab.host.recordedNavigations.last?.action == .returnToEntry(
            key: "home", url: URL(string: "https://fyre.local/home")!, left: left
        ))
        await tab.close()
    }

    // MARK: - What Goes

    nonisolated static let textControls = [
        #"<TextField name="text" value="§" />"#, #"<TextField name="text" axis="vertical" value="§" />"#,
        #"<SecureField name="text" value="§" />"#, #"<TextEditor name="text" value="§" />"#,
    ]

    @Test("A field has the text of the next page, and nothing brings back what the user has typed", arguments: textControls, ["", "new"])
    func typedText(control: String, newText: String) async throws {
        func page(_ text: String) -> TestTab.Markup { .plain("<VStack>\(control.replacing("§", with: text))</VStack>") }
        let tab = try await TestTab(page(""))
        var editor: NSTextView? { tab.window.window.firstResponder as? NSTextView }
        func field() -> NSView? { tab.window.all(NSView.self).first { ($0 as? NSTextField)?.isEditable ?? ($0 is NSTextView) } }
        func shownText() -> String? { (field() as? NSTextField)?.stringValue ?? (field() as? NSTextView)?.string }
        let atTheCursor = NSRange(location: NSNotFound, length: 0)
        tab.window.window.makeFirstResponder(field())
        await tab.settle()
        for key in "secret" { tab.window.press(KeyEquivalent(key)) }
        #expect(await waitUntil { tab.texts.last == "secret" })
        if !control.contains("Secure") {
            // A word that an input method still composes.
            editor?.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: atTheCursor)
        }
        await tab.settle()

        try tab.show(page(newText), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") && shownText() == newText }, "\(shownText() ?? "")")
        await tab.settle()
        let node = try #require(tab.node { $0.isTextField })
        func textsOfPage() -> [String] {
            tab.host.recordedInputs.compactMap { input in
                if case .editControl(node.id, .text(let text, _, _), _, _, _) = input.event { text } else { nil }
            }
        }
        #expect(editor?.hasMarkedText() != true)
        for manager in [editor, field()].compactMap(\.?.undoManager) {
            for _ in 0..<4 { manager.undo() }
        }
        await tab.settle()
        #expect(shownText() == newText && textsOfPage().isEmpty, "\(shownText() ?? ""), \(textsOfPage())")

        // The user can type on, or into the field again.
        if editor == nil { tab.window.window.makeFirstResponder(field()) }
        await tab.settle()
        editor?.setSelectedRange(NSRange(location: newText.count, length: 0))
        tab.window.press("x")
        #expect(await waitUntil { textsOfPage() == ["\(newText)x"] }, "\(textsOfPage())")
        await tab.close()
    }

    @Test("A sheet of the last page closes, unless the next page wants to show it, too", arguments: [false, true])
    func openSheet(isWanted: Bool) async throws {
        func page(_ name: String, isOpen: Bool) -> TestTab.Markup {
            .plain("""
            <VStack open="\(isOpen)" style="sheet(isPresented: attr(open), content: :more)">
                <Text>\(name)</Text><Text template="more">More of \(name)</Text>
            </VStack>
            """)
        }
        let tab = try await TestTab(page("One", isOpen: true))
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        try tab.show(page("Two", isOpen: isWanted), key: "two", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("two") && tab.window.window.sheets.count == (isWanted ? 1 : 0) })
        await tab.close()
    }

    @Test("What the user presses or opens gets new views, and a layout keeps them", arguments: [
        ("Button", true), ("Picker", true), ("Toggle", true), ("HStack", false), ("GroupBox", false),
    ], ["", #" id="it""#])
    func views(element: (tagName: String, isNew: Bool), id: String) async throws {
        @MainActor final class Views {
            var ids: [UUID] = []
        }
        struct Witness: View {
            let views: Views
            @State private var id = UUID()

            var body: some View { SwiftUI.Text("Label").onAppear { views.ids.append(id) } }
        }
        let views = Views()
        let registry = FyreElementRegistry.standard()
        registry.registerView("Witness") { _ in Witness(views: views) }
        let tab = try await TestTab(.plain("<Text>Start</Text>"), registry: registry)
        func page(_ title: String) -> TestTab.Markup {
            .plain("<VStack><Text>\(title)</Text><\(element.tagName)\(id)><Witness /></\(element.tagName)></VStack>")
        }
        try tab.show(page("One"), key: "one", index: 1, hint: nil)
        #expect(await waitUntil { tab.shows("one") })
        #expect(await waitUntil(timeout: .seconds(5)) { !views.ids.isEmpty })
        await tab.settle()
        // SwiftUI can draw a label more than once.
        let before = views.ids
        try tab.show(page("Two"), key: "two", index: 2, hint: nil)
        #expect(await waitUntil { tab.shows("two") })
        await tab.settle()
        #expect((views.ids != before) == element.isNew)
        await tab.close()
    }

    // MARK: - What the App Sees

    @Test("A view of the app hears of the new address and the new title", arguments: [FyreNavigationKind.committed, .sameDocumentReplace])
    func addressInApp(kind: FyreNavigationKind) async throws {
        struct Bar: View {
            let session: FyreTabSession

            var body: some View { SwiftUI.Text("\(session.url?.lastPathComponent ?? ""), \(session.title ?? "")") }
        }
        let tab = try await TestTab(mail("One"))
        let window = HostedWindow(Bar(session: tab.session), size: CGSize(width: 300, height: 40))
        func shows(_ text: String) -> Bool { window.accessibilityElements.flatMap(\.all).contains { $0.value == text } }
        #expect(await waitUntil { shows("home, ") })
        if kind == .committed {
            try tab.show(mail("Two"), key: "two", index: 1, hint: nil, title: "Two letters")
        } else {
            tab.host.emitNavigation(FyreNavigationEvent(
                tabID: tab.session.id, kind: kind, url: URL(string: "https://fyre.local/two")!, title: "Two letters", entryKey: "home"
            ))
        }
        #expect(await waitUntil { shows("two, Two letters") })
        window.close()
        await tab.close()
    }

    // MARK: - VoiceOver

    @Test("VoiceOver hears of a page that comes in place, and keeps its place in a field", arguments: [false, true])
    func voiceOver(isTyping: Bool) async throws {
        var pages: [String] = []
        FyreAccessibilityAnnouncementDispatcher.onPageChange = { pages.append("\($0 ?? "no title"), \($1)") }
        defer { FyreAccessibilityAnnouncementDispatcher.onPageChange = nil }
        let tab = try await TestTab(mail("One"))
        if isTyping { tab.window.window.makeFirstResponder(tab.window.all(NSTextField.self).first) }
        await tab.settle()
        try tab.show(mail("Two"), key: "two", index: 1, hint: nil, title: "Two")
        #expect(await waitUntil { pages == ["Two, \(isTyping)"] }, "\(pages)")
        // SwiftUI tells it of a page that slides in.
        try tab.show(mail("Three"), key: "three", index: 2, title: "Three")
        #expect(await waitUntil { tab.isTopOfStack("three") })
        await tab.settle()
        #expect(pages.count == 1)
        await tab.close()
    }
}

private extension FyreSubtreeNode {
    func all(_ tagName: String) -> [FyreSubtreeNode] {
        (self.tagName == tagName ? [self] : []) + children.flatMap { $0.all(tagName) }
    }
}
#endif
