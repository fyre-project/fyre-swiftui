#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// A page that another one covers stays as it is, until the user comes back to it.
@MainActor
@Suite("Kept pages", .oneAtATime)
struct KeptPageTests {
    enum Container: String, CaseIterable {
        case vStack, lazyVStack, list, table, form

        /// Nothing in it has an `id`.
        func page(rows: [String]) -> String {
            switch self {
            case .vStack: "<ScrollView><VStack>\(texts(rows))</VStack></ScrollView>"
            case .lazyVStack: "<ScrollView><LazyVStack>\(texts(rows))</LazyVStack></ScrollView>"
            case .list: "<List>\(texts(rows))</List>"
            case .table: """
                <Table><TableColumn title="Name" />\(rows.map { "<TableRow><Text>\($0)</Text></TableRow>" }.joined())</Table>
                """
            case .form: #"<Form style="formStyle(.grouped)">\#(texts(rows))</Form>"#
            }
        }

        private func texts(_ rows: [String]) -> String {
            rows.map { "<Text>\($0)</Text>" }.joined()
        }
    }

    enum Change: CaseIterable {
        case none, rowInFront, rowAtTheEnd, bannerInFront

        func page(_ container: Container) -> String {
            let rows = (0..<300).map { "Row \($0)" }
            return switch self {
            case .none: container.page(rows: rows)
            case .rowInFront: container.page(rows: ["New"] + rows)
            case .rowAtTheEnd: container.page(rows: rows + ["New"])
            // Everything else is still the same element.
            case .bannerInFront: "<Text>New</Text>\(container.page(rows: rows))"
            }
        }
    }

    @Test("After a push and back, the page is where it was", arguments: Container.allCases, Change.allCases)
    func pushAndBack(container: Container, change: Change) async throws {
        for goesBackByHand in [false, true] {
            let tab = try await TestTab(.stack(Change.none.page(container)))
            let scrollView = try #require(tab.scrollViews.first)
            let jumps = tab.scroll(scrollView, to: 1500)

            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })

            if goesBackByHand {
                tab.session.navigation.path = []
                #expect(await waitUntil { tab.scrollViews.first === scrollView })
            }
            try tab.show(.stack(change.page(container)), key: "home", index: 0)
            #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
            #expect(await waitUntil { tab.scrollViews.first === scrollView })
            await tab.settle()
            #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
            #expect(jumps.positions.isEmpty)
            // The engine hears where the new nodes are. The header of a table covers its top.
            let node = try #require(tab.node(where: \.isScrollContainer))
            let offset = 1500 + Double(scrollView.contentView.contentInsets.top)
            #expect(await waitUntil { tab.session.geometry.scrollPosition(for: node.id)?.offsetY == offset })
            await tab.close()
        }
    }

    @Test("A list of ten thousand rows is where it was")
    func longList() async throws {
        let rows = (0..<10_000).map { "Row \($0)" }
        let tab = try await TestTab(.stack(Container.list.page(rows: rows)))
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 60_000)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        try tab.show(.stack(Container.list.page(rows: rows + ["New"])), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        await tab.settle()
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A page that a script has pushed changes nothing on the page before", arguments: Container.allCases)
    func pushState(container: Container) async throws {
        let tab = try await TestTab(.stack(Change.none.page(container)))
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        let stack = try #require(tab.node { $0.tagName == "NavigationStack" })
        let content = try #require(stack.children.first)
        let row = try #require(tab.node { $0.textValue == "Row 100" })

        tab.event(.sameDocumentPush, key: "detail", index: 1)
        let detail = try tab.parse("<Text>Detail</Text>")
        tab.send([
            .removeNode(nodeID: content.id),
            .insertSubtree(parentID: stack.id, previousSiblingID: nil, node: detail),
        ])
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        #expect(row.textValue == "Row 100")

        // The page changes only later, because the script has to ask the server first.
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).isFrozen)
        tab.send([
            .removeNode(nodeID: detail.id),
            .insertSubtree(parentID: stack.id, previousSiblingID: nil, node: try tab.parse(Change.rowAtTheEnd.page(container))),
        ])
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("If the script changes nothing, the user can use the page after a second")
    func pushStateWithoutChange() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        var naps: [Duration] = []
        var (stream, continuation) = AsyncStream<Void>.makeStream()
        tab.session.sleep = { duration in
            naps.append(duration)
            for await _ in stream { break }
        }
        tab.event(.sameDocumentPush, key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") })
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && naps == [.seconds(1)] })
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).isFrozen)
        continuation.yield()
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        (stream, continuation) = AsyncStream<Void>.makeStream()
        await tab.close()
    }

    @Test("No modifier builds the page again when another one covers it", arguments: [
        "accessibilityLabel(\"Rows\")",
        "alert(\"Title\", isPresented: attr(open), actions: :actions)",
        "background(content: :actions)",
        "confirmationDialog(\"Title\", isPresented: attr(open), actions: :actions)",
        "contextMenu(menuItems: :actions)",
        "defaultFocus(attr(focus), \"a\")",
        "dialogSuppressionToggle(isSuppressed: attr(open))",
        "draggable(\"Text\")",
        "findNavigator(isPresented: attr(open))",
        "focused(attr(open))",
        "focused(attr(focus), equals: \"a\")",
        "gesture(TapGesture().onEnded(tapped))",
        "onAppear(perform: appeared).task(action: loaded)",
        "onHover(perform: hovered).onTapGesture(perform: tapped)",
        "popover(isPresented: attr(open), content: :actions)",
        "searchable(text: attr(query))",
        "sensoryFeedback(.success, trigger: open)",
        "sheet(isPresented: attr(open), content: :actions)",
    ])
    func modifiers(style: String) async throws {
        if #unavailable(macOS 26), style.hasPrefix("findNavigator") { return }
        let rows = (0..<300).map { "<Text>Row \($0)</Text>" }.joined()
        let page = TestTab.Markup.stack("""
        <VStack style='\(style)'>
            <ScrollView><VStack>\(rows)</VStack></ScrollView><Text template="actions">Actions</Text>
        </VStack>
        """)
        let tab = try await TestTab(page)
        #expect(tab.session.debugDiagnostics.map(\.message).isEmpty)
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        try tab.show(page, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        await tab.settle()
        #expect(tab.scrollViews.first === scrollView)
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A page with scrollPosition(id:) stays where the user has left it, and hears of it again")
    func rowPosition() async throws {
        let rows = (0..<100).map { #"<Text id="row-\#($0)" style="frame(height: 40)">Row \#($0)</Text>"# }.joined()
        let page = TestTab.Markup.stack("""
        <ScrollView row="row-10" style="scrollPosition(id: attr(row), anchor: .top)">
            <LazyVStack spacing="0" style="scrollTargetLayout()">\(rows)</LazyVStack>
        </ScrollView>
        """)
        let tab = try await TestTab(page)
        func toldRows() -> [String] {
            let id = tab.node { $0.tagName == "ScrollView" }?.id
            return tab.host.recordedInputs.compactMap { input in
                guard case .customEvent(id, "change", let json?, _) = input.event else { return nil }
                return json.firstMatch(of: /row-\d+/).map { String($0.output) }
            }
        }
        let scrollView = try #require(tab.scrollViews.first)
        let start = scrollView.contentView.bounds.minY
        tab.window.scroll(scrollView, by: 500)
        #expect(await waitUntil { toldRows().count == 1 })
        let told = toldRows()
        await tab.settle()
        let place = scrollView.contentView.bounds.minY
        #expect(place == start + 500)

        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        try tab.show(page, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        #expect(await waitUntil { toldRows() == told }, "\(toldRows())")
        await tab.settle()
        #expect(scrollView.contentView.bounds.minY == place)
        await tab.close()
    }

    @Test("A sheet changes nothing on the page behind it", arguments: [false, true])
    func sheet(hasStack: Bool) async throws {
        let content = "<VStack><TextField value=\"abc\" />\(Change.none.page(.vStack))</VStack>"
        let home = hasStack ? TestTab.Markup.stack(content) : .plain(content)
        let tab = try await TestTab(home)
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        let editableField = tab.window.all(NSTextField.self).first(where: \.isEditable)
        let field = try #require(editableField)
        tab.window.window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
        await tab.settle()
        let page = try #require(tab.session.store.root)

        try tab.show(.plain("<Text>Sheet</Text>"), key: "sheet", index: 1, hint: .sheet)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        await tab.settle()
        func isUnchanged() -> Bool {
            tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)] && jumps.positions.isEmpty
                && tab.window.all(NSTextField.self).contains(field)
                && field.currentEditor()?.selectedRange == NSRange(location: 1, length: 0)
        }
        #expect(isUnchanged())
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).root === page)

        tab.session.navigation.activeSheet = nil
        #expect(await waitUntil { tab.window.window.sheets.isEmpty && !tab.host.recordedNavigations.isEmpty })
        #expect(isUnchanged())
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(isUnchanged())
        // The new page of the engine hears which of its fields has the keyboard.
        let node = try #require(tab.node { $0.tagName == "TextField" })
        #expect(tab.session.pendingFocusNodeID == node.id)
        await tab.close()
    }

    @Test("Each page on the stack and in a sheet has the style of its own <body>")
    func styleOfBody() async throws {
        func page(_ body: String) -> TestTab.Markup { .stack("<VStack><TextField /></VStack>", body: body) }
        let tab = try await TestTab(page(""))
        func fields(in window: NSWindow?) -> [Bool] {
            guard let content = window?.contentView else { return [] }
            return tab.window.all(NSTextField.self, in: content).map(\.isEnabled)
        }
        #expect(await waitUntil { fields(in: tab.window.window) == [true] })
        try tab.show(page("style='disabled(true)'"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && fields(in: tab.window.window) == [false] })
        try tab.show(page(""), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && fields(in: tab.window.window) == [true] })

        try tab.show(page("disabled=''"), key: "sheet", index: 1, hint: .sheet)
        #expect(await waitUntil { fields(in: tab.window.window.attachedSheet) == [false] })
        #expect(fields(in: tab.window.window) == [true])
        await tab.close()
    }

    @Test("A <body> with another `id` keeps the stack of the page before")
    func idOfBody() async throws {
        let content = Change.none.page(.vStack)
        let tab = try await TestTab(.stack(content, body: "id='home'"))
        let stackID = try #require(tab.stackID)
        try tab.show(.stack("<Text>Detail</Text>", body: "id='detail'"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        #expect(tab.stackID == stackID)
        await tab.close()
    }

    @Test("Nobody can use a page before the engine is there")
    func frozenPage() async throws {
        let home = TestTab.Markup.stack("<Button style='frame(width: 300, height: 300)'>Buy</Button>")
        let tab = try await TestTab(home)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination })
        await tab.settle()
        tab.window.click(content: tab.window.hosting.bounds)
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(tab.taps.isEmpty)
        tab.window.click(content: tab.window.hosting.bounds)
        let button = try #require(tab.node { $0.tagName == "Button" })
        #expect(await waitUntil { !tab.taps.isEmpty })
        #expect(tab.taps == [button.id])
        await tab.close()
    }

    @Test("A page that comes back with new nodes hears again what is on the screen")
    func reports() async throws {
        let home = TestTab.Markup.stack("""
        <ScrollView style="onAppear(perform: appeared).task(action: loaded).onGeometryChange(for: .size, action: sized)">
            <Text style="onScrollVisibilityChange(threshold: 0.5, shown)">Home</Text>
        </ScrollView>
        """)
        let names = ["appeared", "loaded", "shown"]
        for goesBackByHand in [false, true] {
            let tab = try await TestTab(home)
            func events() -> [String] {
                let ids = [tab.node { $0.tagName == "ScrollView" }?.id, tab.node { $0.tagName == "Text" }?.id]
                return tab.host.recordedInputs.compactMap { input in
                    guard case .customEvent(let nodeID, let name, _, _) = input.event, ids.contains(nodeID) else { return nil }
                    return name
                }.sorted()
            }
            /// The size can really change while the page slides in.
            func eventsWithoutSize() -> [String] { events().filter { $0 != "sized" } }
            #expect(await waitUntil { eventsWithoutSize() == names && events().contains("sized") })
            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
            await tab.settle()
            if goesBackByHand {
                tab.session.navigation.path = []
                #expect(await waitUntil { !tab.session.hasMountedDestination })
            }
            try tab.show(home, key: "home", index: 0)
            #expect(await waitUntil {
                tab.isTopOfStack("home") && eventsWithoutSize() == names && events().contains("sized")
            })
            await tab.settle()
            #expect(eventsWithoutSize() == names, "By hand: \(goesBackByHand)")
            await tab.close()
        }
    }

    @Test("A password comes back from the engine, even if it has not answered yet", arguments: [false, true])
    func password(isPushedByScript: Bool) async throws {
        func home(_ text: String) -> TestTab.Markup { .stack("<VStack><SecureField value=\"\(text)\" /></VStack>") }
        let tab = try await TestTab(home(""))
        var field: NSSecureTextField? { tab.window.all(NSSecureTextField.self).first }
        tab.window.window.makeFirstResponder(field)
        for key in "secret" { tab.window.press(KeyEquivalent(key)) }
        #expect(await waitUntil { tab.texts.last == "secret" })
        let node = try #require(tab.node { $0.tagName == "SecureField" })

        if isPushedByScript {
            tab.event(.sameDocumentPush, key: "detail", index: 1)
        } else {
            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        }
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        #expect(node.typedText == "••••••")
        if isPushedByScript {
            tab.event(.sameDocumentTraverse, key: "home", index: 0)
            tab.send([.setAttribute(nodeID: node.id, name: "prompt", value: "Password")])
        } else {
            try tab.show(home("secret"), key: "home", index: 0)
        }
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        #expect(await waitUntil { field?.stringValue == "secret" })
        tab.window.window.makeFirstResponder(field)
        field?.currentEditor()?.selectedRange = NSRange(location: 6, length: 0)
        tab.window.press("s")
        #expect(await waitUntil { tab.texts.last == "secrets" })
        #expect(!tab.texts.contains { $0.contains("•") })
        await tab.close()
    }

    /// How a control goes while the user is composing a word in it.
    enum Leaving: CaseIterable {
        case push, sheet, pushState, otherTab, windowCloses
    }

    nonisolated static let textControls = [
        "<TextField value='§' />", "<TextField axis='vertical' value='§' />", "<TextEditor value='§' />",
        "<TextEditor rich='true' value='§' />",
    ]

    @Test("In the middle of a word, the page already has it when the control goes", arguments: textControls, Leaving.allCases)
    func unfinishedWord(control: String, leaving: Leaving) async throws {
        func home(_ text: String) -> TestTab.Markup {
            let control = control.replacing("§", with: text)
            let other = "<Tab title='B' value='b'><Text>B</Text></Tab>"
            return leaving == .otherTab
                ? .plain("<TabView selection='a'><Tab title='A' value='a'>\(control)</Tab>\(other)</TabView>")
                : .stack(control)
        }
        let tab = try await TestTab(home("abc"))
        var field: NSView? {
            tab.window.all(NSView.self).first { ($0 as? NSTextField)?.isEditable ?? ($0 is NSTextView) }
        }
        let atTheCursor = NSRange(location: NSNotFound, length: 0)
        func edit(at position: Int) throws -> NSTextView {
            tab.window.window.makeFirstResponder(field)
            let editor = try #require(tab.window.window.firstResponder as? NSTextView)
            editor.setSelectedRange(NSRange(location: position, length: 0))
            return editor
        }
        let editor = try edit(at: 3)
        await tab.settle()
        editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: atTheCursor)
        #expect(await waitUntil { tab.texts == ["abcか"] })
        await tab.settle()
        let shownField = field
        let node = try #require(tab.node { $0.tagName == "TextField" || $0.tagName == "TextEditor" })
        #expect(tab.words == [
            .ime(nodeID: node.id, phase: .start, text: ""), .ime(nodeID: node.id, phase: .update, text: "か"),
        ])

        switch leaving {
        case .push:
            try tab.show(.stack("<Text>Next</Text>"), key: "next", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("next") && field == nil })
        case .sheet:
            try tab.show(.plain("<Text>Next</Text>"), key: "next", index: 1, hint: .sheet)
            #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        case .pushState:
            tab.event(.sameDocumentPush, key: "next", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("next") && tab.session.hasMountedDestination })
        case .otherTab:
            let tabView = try #require(tab.node { $0.tagName == "TabView" })
            tab.send([.setAttribute(nodeID: tabView.id, name: "selection", value: "b")])
        case .windowCloses:
            tab.window.close()
        }
        // An input method can finish the word only now. A field has already done that, if it is no longer in the window.
        if editor.hasMarkedText() { editor.insertText("か", replacementRange: atTheCursor) }
        await tab.settle()
        #expect(tab.texts == ["abcか"])
        #expect(node.typedText == "abcか")
        func text(in field: NSView?) -> String? { (field as? NSTextField)?.stringValue ?? (field as? NSTextView)?.string }
        #expect(text(in: shownField) == "abcか")
        guard leaving == .push || leaving == .sheet else { return await tab.close() }

        // A page that another one covers hears nothing more.
        #expect(tab.words.count == 2)
        try tab.show(home("abcか"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        #expect(await waitUntil { text(in: field) == "abcか" }, "\(text(in: field) ?? "")")
        _ = try edit(at: 4)
        tab.window.press("d")
        #expect(await waitUntil { tab.texts == ["abcか", "abcかd"] }, "\(tab.texts)")
        #expect(tab.words.count == 2)
        await tab.close()
    }

    /// When an input method finishes a word that the user was composing while another page covered the editor.
    enum LateWord: CaseIterable {
        case none, never, whileCovered
    }

    @Test("An editor on a page that has come back has the text of the page, and takes keys", arguments: [false, true], LateWord.allCases)
    func textEditor(isRich: Bool, lateWord: LateWord) async throws {
        let home = TestTab.Markup.stack(#"<TextEditor rich="\#(isRich)" value="abc" />"#)
        let tab = try await TestTab(home)
        let editor = try #require(tab.window.all(NSTextView.self).first)
        let end = NSRange(location: 3, length: 0)
        if lateWord != .none { tab.window.window.makeFirstResponder(editor) }
        await tab.settle()
        var texts: [String] = []
        if lateWord == .never {
            editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
            texts = ["abcか"]
        }
        #expect(await waitUntil { tab.texts == texts })
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.window.all(NSTextView.self).isEmpty })
        if lateWord == .whileCovered { editor.insertText("か", replacementRange: end) }
        await tab.settle()

        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        #expect(await waitUntil { tab.window.all(NSTextView.self).first === editor && editor.string == "abc" })
        #expect(tab.texts == texts)
        tab.window.window.makeFirstResponder(editor)
        editor.setSelectedRange(end)
        tab.window.press("d")
        #expect(await waitUntil { tab.texts == texts + ["abcd"] })
        #expect(tab.node { $0.tagName == "TextEditor" }?.typedText == "abcd")
        await tab.close()
    }

    @Test("An old page is empty until the engine has sent it")
    func oldPage() async throws {
        let home = TestTab.Markup.stack(Change.none.page(.vStack))
        let tab = try await TestTab(home)
        tab.session.navigation.maxCoveredPages = 1
        for (index, key) in ["one", "two"].enumerated() {
            try tab.show(.stack("<Text>\(key)</Text>"), key: key, index: index + 1)
            #expect(await waitUntil { tab.isTopOfStack(key) })
        }
        #expect(tab.session.navigation.coveredPage(for: "home") == nil)
        #expect(tab.session.navigation.coveredPage(for: "one") != nil)
        await tab.settle()
        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination })
        await tab.settle()
        #expect(tab.scrollViews.isEmpty)
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { tab.scrollViews.count == 1 })
        await tab.close()
    }

    @Test("Addresses on a covered page are still relative to it")
    func addresses() async throws {
        let home = TestTab.Markup.stack("<Text>Home</Text>")
        let tab = try await TestTab(home)
        let node = try #require(tab.node { $0.tagName == "Text" })
        let url = tab.session.navigation.activeURL
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") })
        let detail = try #require(tab.node { $0.tagName == "Text" })
        #expect(tab.session.pageURL(of: node) == url)
        #expect(tab.session.pageURL(of: detail)?.path == "/detail")
        // The page that slides away keeps its address, too.
        tab.session.navigation.path = []
        #expect(tab.session.pageURL(of: node) == url)
        #expect(tab.session.pageURL(of: detail)?.path == "/detail")
        await tab.close()
    }

    @Test("A view that the page has opened stays open while a page or a sheet covers it", arguments: [false, true])
    func openedView(isSheet: Bool) async throws {
        let home = TestTab.Markup.stack("""
        <VStack open="true" style="navigationDestination(isPresented: attr(open), destination: :inside)">
            <Text>Home</Text>
            <VStack template="inside">\(Change.none.page(.vStack))</VStack>
        </VStack>
        """)
        let tab = try await TestTab(home)
        #expect(await waitUntil { tab.scrollViews.count == 1 })
        await tab.settle()
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)

        if isSheet {
            try tab.show(.plain("<Text>Sheet</Text>"), key: "next", index: 1, hint: .sheet)
            #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        } else {
            try tab.show(.stack("<Text>Detail</Text>"), key: "next", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("next") && tab.scrollViews.isEmpty })
        }
        await tab.settle()
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        await tab.settle()
        #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
        #expect(jumps.positions.isEmpty)
        // Nobody has closed it.
        #expect(!tab.host.recordedInputs.contains { if case .customEvent(_, "dismiss", _, _) = $0.event { true } else { false } })
        await tab.close()
    }

    @Test("When the user goes back past a view that the page has opened, the page hears it, and can open it again")
    func closedView() async throws {
        func home(_ open: String) -> TestTab.Markup {
            .stack("""
            <VStack open="\(open)" style="navigationDestination(isPresented: attr(open), destination: :inside)">
                <Text>Home</Text><Text template="inside">Inside</Text>
            </VStack>
            """)
        }
        let tab = try await TestTab(home("true"))
        func views() -> Int {
            tab.stackItems.count { if case .view = $0 { true } else { false } }
        }
        func dismissals() -> [FyreNodeID] {
            tab.host.recordedInputs.compactMap { if case .customEvent(let id, "dismiss", _, _) = $0.event { id } else { nil } }
        }
        #expect(await waitUntil { views() == 1 })
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.stackItems.count == 2 })

        // The menu of the back button goes straight to the first page, which cannot hear anything yet.
        tab.session.setStackItems([], in: try #require(tab.stackID))
        #expect(await waitUntil { tab.session.navigation.path.isEmpty && views() == 0 })
        #expect(dismissals().isEmpty)
        try tab.show(home("true"), key: "home", index: 0)
        #expect(await waitUntil { !dismissals().isEmpty })
        let node = try #require(tab.node { $0.tagName == "VStack" })
        #expect(dismissals() == [node.id])
        #expect(views() == 0)

        // Nobody sees that the attribute was away.
        tab.send([
            .setAttribute(nodeID: node.id, name: "open", value: "false"),
            .setAttribute(nodeID: node.id, name: "open", value: "true"),
        ])
        #expect(await waitUntil { views() == 1 })
        tab.session.setStackItems([], in: try #require(tab.stackID))
        #expect(await waitUntil { dismissals() == [node.id, node.id] })
        #expect(views() == 0)
        // The page takes the element away, and with it the view.
        tab.send([
            .setAttribute(nodeID: node.id, name: "open", value: "false"),
            .setAttribute(nodeID: node.id, name: "open", value: "true"),
        ])
        #expect(await waitUntil { views() == 1 })
        tab.send([.removeNode(nodeID: node.id)])
        #expect(await waitUntil { views() == 0 })
        await tab.close()
    }

    @Test("An inspector stays open behind a sheet")
    func inspector() async throws {
        let home = TestTab.Markup.stack("""
        <VStack open="true" style="inspector(isPresented: attr(open), content: :inside)">
            <Text>Home</Text>
            <VStack template="inside">\(Change.none.page(.vStack))</VStack>
        </VStack>
        """)
        let tab = try await TestTab(home)
        #expect(await waitUntil { tab.scrollViews.count == 1 })
        await tab.settle()
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        try tab.show(.plain("<Text>Sheet</Text>"), key: "next", index: 1, hint: .sheet)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        await tab.settle()
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.window.window.sheets.isEmpty })
        await tab.settle()
        #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A page opens one view after the other, or one from inside the other")
    func severalOpenedViews() async throws {
        let style = "navigationDestination(isPresented: attr(open), destination: :inside)"
        let tab = try await TestTab(.stack("""
        <VStack>
            <VStack id="a" open="true" style="\(style)"><Text template="inside">A</Text></VStack>
            <VStack id="b" style="\(style)">
                <VStack template="inside" id="c" style="\(style)"><Text>B</Text><Text template="inside">C</Text></VStack>
            </VStack>
        </VStack>
        """))
        func ids() -> [String?] {
            tab.stackItems.map { item in
                guard case .view(let id) = item else { return nil }
                return tab.session.navigation.openedViews.first { $0.id == id }?.node.explicitID
            }
        }
        func set(_ id: String, _ isOpen: Bool) throws {
            let node = try #require(tab.node { $0.explicitID == id })
            tab.send([.setAttribute(nodeID: node.id, name: "open", value: "\(isOpen)")])
        }
        #expect(await waitUntil { ids() == ["a"] })
        try set("a", false)
        #expect(await waitUntil { ids() == [] })
        await tab.settle()
        try set("b", true)
        #expect(await waitUntil { ids() == ["b"] })
        await tab.settle()
        try set("c", true)
        #expect(await waitUntil { ids() == ["b", "c"] })
        await tab.settle()
        try set("b", false)
        #expect(await waitUntil { ids() == [] })
        await tab.close()
    }

    @Test("Only the stack with the element shows what it opens")
    func openedViewOfOneStack() async throws {
        let tab = try await TestTab(.plain("""
        <HStack>
            <NavigationStack id="a">
                <VStack open="true" style="navigationDestination(isPresented: attr(open), destination: :inside)">
                    <Text>One</Text><Text template="inside">Inside</Text>
                </VStack>
            </NavigationStack>
            <NavigationStack id="b"><Text>Two</Text></NavigationStack>
        </HStack>
        """))
        let stacks = ["a", "b"].compactMap { id in tab.node { $0.explicitID == id }?.viewID }
        #expect(await waitUntil { stacks.map { tab.session.stackItems(in: $0).count } == [1, 0] })
        await tab.close()
    }

    @Test("A page gets its files back, and both states of a document share them")
    func files() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        let files = tab.session.pageFiles
        let node = try #require(tab.node { $0.tagName == "Text" })

        tab.event(.sameDocumentPush, key: "state", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("state") })
        #expect(tab.session.pageFiles === files)

        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 2)
        #expect(await waitUntil { tab.isTopOfStack("detail") })
        #expect(tab.session.pageFiles !== files)
        #expect(tab.session.files(ofPageWith: node) === files)

        try tab.show(.stack("<Text>Home</Text>"), key: "state", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("state") })
        #expect(tab.session.pageFiles === files)
        await tab.close()
    }

    @Test("What a script changes on the page that the user has come back to is animated")
    func animatedReturn() async throws {
        let tab = try await TestTab(.stack("<Rectangle style='fill(.red).frame(width: 40, height: 40).offset(x: 0)' />"))
        tab.engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "15.0", reducedMotion: false))
        tab.event(.sameDocumentPush, key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        // The second in which the script has to answer never ends.
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        tab.session.sleep = { _ in for await _ in stream { break } }
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        var last = await settledDrawing { tab.window.draw() }

        let box = try #require(tab.node { $0.tagName == "Rectangle" })
        _ = tab.host.emitOps(tabID: tab.session.id, ops: [
            .setAttribute(nodeID: box.id, name: "style", value: "fill(.red).frame(width: 40, height: 40).offset(x: 80)")
        ], animation: ".linear(duration: 1)")
        var pictures = 0
        _ = await waitUntilStill {
            let picture = tab.window.draw()
            if picture != last {
                last = picture
                pictures += 1
            }
            return pictures > 0 ? min(pictures, 3) : nil
        }
        #expect(pictures > 1)
        #expect(!tab.session.page(for: tab.session.navigation.rootEntry).isFrozen)
        continuation.finish()
        await tab.close()
    }

    // MARK: - Failures

    @Test("When going back fails, the page is there again and can be used")
    func failedPop() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.stack("<TextField prompt=\"Detail\" />"), key: "detail", index: 1)
        func field() -> NSTextField? { tab.window.all(NSTextField.self).first(where: \.isEditable) }
        #expect(await waitUntil { tab.isTopOfStack("detail") && field() != nil })
        await tab.settle()

        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination && !tab.host.recordedNavigations.isEmpty })
        tab.fail()
        #expect(await waitUntil { tab.isTopOfStack("detail") && field()?.isEnabled == true })
        #expect(tab.session.lastNavigationError == "Offline")
        #expect(!tab.session.page(for: tab.session.navigation.topEntry).isFrozen)
        await tab.settle()
        tab.window.window.makeFirstResponder(field())
        tab.window.press("a")
        #expect(await waitUntil { tab.texts == ["a"] })

        // The next time it works.
        tab.session.navigation.path = []
        try tab.show(.stack("<Text>Home</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        await tab.close()
    }

    @Test("When closing a sheet or a cover fails, it opens again", arguments: [FyrePresentationHint.sheet, .fullScreenCover], [false, true])
    func failedClose(hint: FyrePresentationHint, isImmediate: Bool) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.plain("<Text>Modal</Text>"), key: "modal", index: 1, hint: hint)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        await tab.settle()

        if hint == .sheet {
            tab.session.navigation.activeSheet = nil
        } else {
            tab.session.navigation.activeFullScreenCover = nil
        }
        if !isImmediate {
            #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        }
        tab.fail()
        #expect(await waitUntil { tab.session.lastNavigationError == "Offline" })
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        #expect(tab.session.navigation.topEntry?.id == "modal")
        #expect(!tab.session.page(for: tab.session.navigation.topEntry).isFrozen)
        await tab.settle()
        #expect(tab.window.window.sheets.count == 1)
        await tab.close()
    }
}

/// How far a scroll view has moved away from where it should stay.
@MainActor
private final class Jumps: NSObject {
    private(set) var positions: [CGFloat] = []
    private let y: CGFloat

    init(of scrollView: NSScrollView, from y: CGFloat) {
        self.y = y
        super.init()
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(move), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
    }

    @objc private func move(_ notification: Notification) {
        guard let position = (notification.object as? NSView)?.bounds.minY, abs(position - y) > 1 else { return }
        positions.append(position)
    }
}

/// A tab in a window, and an engine that sends it whatever a test wants.
@MainActor
private final class TestTab {
    struct Markup {
        let text: String

        static func stack(_ children: String, body attributes: String = "") -> Markup {
            Markup(text: "<body \(attributes)><NavigationStack>\(children)</NavigationStack></body>")
        }

        static func plain(_ children: String) -> Markup {
            Markup(text: "<body>\(children)</body>")
        }
    }

    let host = ProgrammaticMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    /// Every page has nodes with other numbers.
    private var nextID: FyreNodeID = 1

    init(_ markup: Markup) async throws {
        engine = FyreEngine(host: host)
        engine.additionalSites = ["https://fyre.local"]
        session = try await engine.openTab()
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400))
        try show(markup, key: "home", index: 0)
        #expect(await waitUntil { self.isTopOfStack("home") })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func parse(_ vml: String) throws -> FyreSubtreeNode {
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        return root.kind == .document ? try #require(root.children.first) : root
    }

    /// Sends a page as an engine does: first its nodes, and then the event.
    func show(_ markup: Markup, key: String, index: Int, hint: FyrePresentationHint? = nil) throws {
        send([.resetDocument(root: try parse(markup.text))])
        event(.committed, key: key, index: index, hint: hint)
    }

    func send(_ ops: [RenderOp]) {
        _ = host.emitOps(tabID: session.id, ops: ops)
    }

    func event(_ kind: FyreNavigationKind, key: String, index: Int, hint: FyrePresentationHint? = nil) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id,
            kind: kind,
            url: URL(string: "https://fyre.local/\(key)")!,
            entryIndex: index,
            entryKey: key,
            presentationHint: hint
        ))
    }

    /// The engine cannot go back.
    func fail() {
        host.emitNavigationFailure(tabID: session.id, url: URL(string: "https://fyre.local/home")!, errorDescription: "Offline")
    }

    /// The elements that the user has tapped.
    var taps: [FyreNodeID] {
        host.recordedInputs.compactMap { if case .activate(let nodeID) = $0.event { nodeID } else { nil } }
    }

    /// The texts that the user has typed.
    var texts: [String] {
        host.recordedInputs.compactMap { input in
            if case .editControl(_, .text(let text, _, _), _, _) = input.event { text } else { nil }
        }
    }

    /// What the page has heard about words that an input method composes.
    var words: [FyreInputEvent] {
        host.recordedInputs.map(\.event).filter { if case .ime = $0 { true } else { false } }
    }

    func isTopOfStack(_ key: String) -> Bool {
        session.navigation.topPageEntry?.id == key && session.navigation.activeCommittedEntryKey == key
    }

    func node(where matches: (FyreNode) -> Bool) -> FyreNode? {
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            if matches(node) { return node }
            stack += node.children.reversed()
        }
        return nil
    }

    var scrollViews: [NSScrollView] { window.all(NSScrollView.self) }

    var stackID: FyreNodeID? { session.store.navigationStackNode()?.viewID }

    /// What the native stack shows in front of its first page.
    var stackItems: [FyreStackItem] { stackID.map(session.stackItems) ?? [] }

    /// Returns every position that the scroll view has from now on, if it is another one.
    func scroll(_ scrollView: NSScrollView, to y: CGFloat) -> Jumps {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window.layout()
        return Jumps(of: scrollView, from: y)
    }

    /// Waits until nothing moves any more.
    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return scrollViews.map(\.contentView.bounds)
        }
    }
}

extension HostedWindow {
    fileprivate func all<V: NSView>(_ type: V.Type, in view: NSView? = nil) -> [V] {
        var found: [V] = []
        var views = [view ?? hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }
}
#endif
