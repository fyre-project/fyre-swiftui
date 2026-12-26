#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A script says how its next page opens, with `document.startViewTransition({ types, update })` (#320). Often it is the same document as
/// the one before, and some routers say it only when the client shows the new entry in place already (client-spec 9.1).
@MainActor
@Suite("Pushes and sheets that a script asks for", .oneAtATime)
struct ViewTransitionTests {
    /// When the client hears of the hint.
    enum Moment: CaseIterable { case withTheEntry, later }

    private func open(_ key: String, index: Int, from last: Int, hint: FyrePresentationHint, _ moment: Moment, in tab: TestTab) async {
        if moment == .withTheEntry { return tab.event(.sameDocumentPush, key: key, index: index, hint: hint) }
        tab.event(.sameDocumentPush, key: key, index: last + 1, hint: nil)
        #expect(await waitUntil { tab.shows(key) })
        await tab.settle()
        tab.event(.sameDocumentReplace, key: key, index: index, hint: hint)
    }

    private func left(_ keys: [String], for key: String) -> ProgrammaticMockHost.NavigationAction {
        .returnToEntry(key: key, url: URL(string: "https://fyre.local/\(key)")!, left: keys)
    }

    @Test("The page below stays as it is, and the next one opens in front of it", arguments: [
        FyrePresentationHint.push, .sheet, .fullScreenCover,
    ], Moment.allCases)
    func opens(hint: FyrePresentationHint, moment: Moment) async throws {
        let rows = (0..<40).map { "<Text style='frame(height: 30)'>Row \($0)</Text>" }.joined()
        let tab = try await TestTab(.plain("""
        <VStack><Text id="status">All orders</Text><TextField name="note" /><ScrollView><VStack>\(rows)</VStack></ScrollView></VStack>
        """))
        let field = try #require(tab.window.all(NSTextField.self).first { $0.isEditable })
        tab.window.window.makeFirstResponder(field)
        for key in "abc" { tab.window.press(KeyEquivalent(key)) }
        #expect(await waitUntil { tab.texts.last == "abc" })
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 200)
        await tab.settle()

        await open("new", index: 1, from: 0, hint: hint, moment, in: tab)
        let navigation = tab.session.navigation
        #expect(await waitUntil { (navigation.path.last ?? navigation.activeSheet ?? navigation.activeFullScreenCover)?.entryKey == "new" })
        #expect(navigation.path.count == (hint == .push ? 1 : 0) && (navigation.activeSheet != nil) == (hint == .sheet))
        #expect(navigation.rootEntry?.entryKey == "home" && tab.session.pageURL?.lastPathComponent == "new" && tab.shows("new"))
        let status = try #require(tab.node { $0.explicitID == "status" }?.children.first)
        tab.send([.setText(nodeID: status.id, text: "A new order")])
        #expect(await waitUntil { tab.node { $0.explicitID == "status" }?.textContent == "A new order" })

        // The page below is another copy of the document.
        let below = tab.session.page(for: navigation.rootEntry)
        #expect(below.isFrozen && below.root?.descendant(withID: "status")?.textContent == "All orders")
        if hint != .push {
            #expect(await waitUntil { tab.window.sheetAccessibilityElements.flatMap(\.all).contains { $0.value == "A new order" } })
            #expect(field.stringValue == "abc" && scrollView.contentView.bounds.minY == 200)
        }
        #expect(jumps.positions.isEmpty)

        if hint == .push { navigation.path = [] } else { tab.window.window.sheets.first?.cancelOperation(nil) }
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [left(["new"], for: "home")] })
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        tab.send([.setText(nodeID: status.id, text: "All orders")])
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.page(for: navigation.rootEntry).isFrozen })
        #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        await tab.settle()
        #expect(tab.scrollViews.first === scrollView && jumps.positions.isEmpty)
        #expect(tab.node { $0.tagName == "TextField" }?.typedText == "abc")
        await tab.close()
    }

    @Test("Back at the start, there is only this one page", arguments: Moment.allCases, [FyrePresentationHint.push, .sheet])
    func start(moment: Moment, last: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.stack("<Text>Cart</Text>"), key: "cart", index: 1)
        try tab.show(.stack("<Text id='status'>Pay</Text>"), key: "pay", index: 2, hint: last)
        #expect(await waitUntil { tab.shows("pay") })
        await tab.settle()

        await open("thanks", index: 0, from: 2, hint: .popToRoot, moment, in: tab)
        let status = try #require(tab.node { $0.explicitID == "status" }?.children.first)
        tab.send([.setText(nodeID: status.id, text: "Thank you")])
        #expect(await waitUntil { tab.isTopOfStack("thanks") && tab.window.window.sheets.isEmpty })
        #expect(await waitUntil { tab.window.accessibilityElements.flatMap(\.all).contains { $0.value == "Thank you" } })
        #expect(tab.session.pages.count == 1 && tab.session.navigation.currentEntryIndex == 0 && tab.window.backItem == nil)
        #expect(tab.session.navigation.coveredPageCount == 0)
        await tab.close()
    }

    @Test("On a sheet that a new start closes, the page stays until the sheet has gone")
    func closingSheet() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.stack("<Text>Login</Text>"), key: "login", index: 1, hint: .sheet)
        func isLoginOnSheet() -> Bool { tab.window.sheetAccessibilityElements.flatMap(\.all).contains { $0.value == "Login" } }
        #expect(await waitUntil(condition: isLoginOnSheet))
        await tab.settle()
        let login = try #require(tab.session.store.root)
        var hasBeenEmpty = false
        try tab.show(.stack("<Text>Welcome</Text>"), key: "welcome", index: 0, hint: .popToRoot)
        #expect(await waitUntil {
            tab.window.layout()
            let isOpen = !tab.window.window.sheets.isEmpty
            if isOpen, !isLoginOnSheet() { hasBeenEmpty = true }
            return !isOpen
        })
        #expect(!hasBeenEmpty)
        // SwiftUI keeps the last sheet of a window on a Mac, so the client takes the elements out of the page.
        #expect(await waitUntil { tab.isTopOfStack("welcome") && login.children.isEmpty })
        await tab.close()
    }

    @Test("A user who has gone back meanwhile stays there", arguments: [FyrePresentationHint.push, .sheet, .popToRoot])
    func userHasGoneBack(hint: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.stack("<Text>Orders</Text>"), key: "orders", index: 1)
        #expect(await waitUntil { tab.shows("orders") })
        tab.event(.sameDocumentPush, key: "new", index: 2, hint: nil)
        #expect(await waitUntil { tab.shows("new") })
        await tab.settle()
        tab.session.navigation.path = []
        tab.event(.sameDocumentReplace, key: "new", index: hint == .popToRoot ? 0 : 2, hint: hint)
        await tab.settle()
        #expect(tab.session.navigation.path.isEmpty && tab.session.navigation.activeSheet == nil)
        #expect(tab.session.navigation.topEntry?.entryKey == "home")
        // The engine has dropped the page between them at the new start.
        let forgotten = hint == .popToRoot ? [ProgrammaticMockHost.NavigationAction.forgetEntry(key: "orders")] : []
        #expect(tab.host.recordedNavigations.map(\.action) == [left(["new", "orders"], for: "home")] + forgotten)

        try tab.show(.stack("<Text>Home</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") })
        await tab.close()
    }

    // MARK: - Pages With Stacks

    /// Two tabs, each with a stack. Only the first one has a value.
    private func tabs(_ name: String) -> TestTab.Markup {
        .plain("""
        <TabView id="tabs">
            <Tab title="Inbox" value="inbox"><NavigationStack id="inbox"><Text>\(name)</Text></NavigationStack></Tab>
            <Tab title="Sound"><NavigationStack id="sound"><Text id="status">Sound</Text><Button id="save">Save</Button></NavigationStack></Tab>
        </TabView>
        """)
    }

    private func stack(_ id: String, in tab: TestTab) -> FyreNode? { tab.node { $0.explicitID == id } }

    /// The entries that this stack on the page in front has above its first page.
    private func entries(in id: String, of tab: TestTab) -> [String] {
        guard let stack = stack(id, in: tab) else { return ["no stack"] }
        return tab.session.navigation.innerStack(stack.viewID)?.path.map(\.entryKey) ?? []
    }

    private func choose(_ id: String, in tab: TestTab) throws {
        let tabView = try #require(tab.node { $0.explicitID == "tabs" }), stack = try #require(stack(id, in: tab))
        let value = TabView.tabValue(for: try #require(stack.parent))
        tab.session.editControl(tabView.id, state: .selection(values: [value]))
        tab.session.userHasChosen(tab: value, of: tabView)
    }

    @Test("A sheet has nothing of what the stacks below it show", arguments: Moment.allCases)
    func sheetOverStacks(moment: Moment) async throws {
        let tab = try await TestTab(tabs("Mail"))
        try tab.show(tabs("Ada"), key: "ada", index: 1)
        #expect(await waitUntil { tab.shows("ada") && entries(in: "inbox", of: tab) == ["ada"] })
        try choose("sound", in: tab)
        try tab.show(tabs("Ada"), key: "loud", index: 2)
        #expect(await waitUntil { tab.shows("loud") && entries(in: "sound", of: tab) == ["loud"] })
        await tab.settle()
        let below = tab.session.navigation.innerStacks

        await open("tone", index: 3, from: 2, hint: .sheet, moment, in: tab)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 && tab.session.navigation.activeSheet?.entryKey == "tone" })
        await tab.settle()
        #expect(entries(in: "inbox", of: tab).isEmpty && entries(in: "sound", of: tab).isEmpty)
        #expect(tab.session.navigation.innerStacks.filter { !$0.path.isEmpty } == below)
        // The sheet shows the tab in which the user is, also if that has no value.
        #expect(stack("sound", in: tab)?.isInSelectedTab == true)

        // A push on the sheet is in the stack there.
        tab.event(.sameDocumentPush, key: "more", index: 4)
        #expect(await waitUntil { entries(in: "sound", of: tab) == ["more"] && tab.shows("more") })
        #expect(tab.session.navigation.activeSheet?.entryKey == "tone")
        await tab.settle()

        tab.window.window.sheets.first?.cancelOperation(nil)
        #expect(await waitUntil { tab.host.recordedNavigations.last?.action == left(["more", "tone"], for: "loud") })
        tab.event(.sameDocumentTraverse, key: "loud", index: 2)
        tab.send([.setAttribute(nodeID: try #require(tab.node { $0.explicitID == "status" }).id, name: "title", value: "New")])
        #expect(await waitUntil { tab.shows("loud") && tab.window.window.sheets.isEmpty })
        #expect(entries(in: "inbox", of: tab) == ["ada"] && entries(in: "sound", of: tab) == ["loud"])
        await tab.close()
    }

    @Test("At a new start, the stacks are empty, also if the page that closes has the same ones", arguments: [FyrePresentationHint.push, .sheet])
    func startWithTabs(last: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Login</Text>"))
        try tab.show(tabs("Mail"), key: "mail", index: 1, hint: last)
        #expect(await waitUntil { tab.shows("mail") })
        try tab.show(tabs("Ada"), key: "ada", index: 2)
        #expect(await waitUntil { tab.shows("ada") && entries(in: "inbox", of: tab) == ["ada"] })
        await tab.settle()

        try tab.show(tabs("Start"), key: "start", index: 0, hint: .popToRoot)
        #expect(await waitUntil { tab.isTopOfStack("start") })
        #expect(entries(in: "inbox", of: tab).isEmpty)
        await tab.settle()
        #expect(entries(in: "inbox", of: tab).isEmpty && tab.window.window.sheets.isEmpty && tab.window.backItem == nil)
        #expect(tab.window.accessibilityElements.flatMap(\.all).contains { $0.value == "Start" })
        await tab.close()
    }

    @Test("A push opens in the stack that the user is in", arguments: Moment.allCases)
    func pushInTab(moment: Moment) async throws {
        let tab = try await TestTab(tabs("Mail"))
        try choose("sound", in: tab)
        tab.session.activate(try #require(tab.node { $0.explicitID == "save" }).id)
        await open("saved", index: 1, from: 0, hint: .push, moment, in: tab)
        #expect(await waitUntil { tab.shows("saved") && entries(in: "sound", of: tab) == ["saved"] })
        #expect(entries(in: "inbox", of: tab).isEmpty && tab.session.navigation.path.isEmpty)
        // If the window closes before SwiftUI has drawn the page, its toolbar can crash.
        await tab.settle()
        await tab.close()
    }

    @Test("Of two stacks next to each other, it is the one with the button", arguments: Moment.allCases, ["left", "right"])
    func pushInColumn(moment: Moment, side: String) async throws {
        func column(_ id: String) -> String { "<NavigationStack id='\(id)'><Button id='\(id)-button'>\(id)</Button></NavigationStack>" }
        let tab = try await TestTab(.plain("<HStack>\(column("left"))\(column("right"))</HStack>"))
        tab.session.activate(try #require(tab.node { $0.explicitID == "\(side)-button" }).id)
        await open("next", index: 1, from: 0, hint: .push, moment, in: tab)
        #expect(await waitUntil { tab.shows("next") && entries(in: side, of: tab) == ["next"] })
        #expect(entries(in: side == "left" ? "right" : "left", of: tab).isEmpty)
        await tab.settle()
        await tab.close()
    }

    @Test("What a script says counts more than the link, also for one in a sidebar", arguments: [
        FyrePresentationHint.push, .sheet, .fullScreenCover, .popToRoot,
    ])
    func linkInSidebar(hint: FyrePresentationHint) async throws {
        let tab = try await TestTab(.plain("""
        <NavigationSplitView>
            <List template="sidebar"><NavigationLink destination="/ada">Ada</NavigationLink></List>
            <NavigationStack template="detail"><Text>Letter</Text></NavigationStack>
        </NavigationSplitView>
        """))
        let link = try #require(tab.node { $0.tagName == "NavigationLink" })
        tab.event(.sameDocumentPush, key: "ada", index: 1, hint: hint, source: link.id)
        #expect(await waitUntil { tab.shows("ada") })
        await tab.settle()
        let navigation = tab.session.navigation
        #expect((navigation.activeSheet != nil) == (hint == .sheet) && (navigation.activeFullScreenCover != nil) == (hint == .fullScreenCover))
        // As in SwiftUI, the link itself shows its page in the next column.
        #expect((navigation.rootEntry?.entryKey == "ada") == [.push, .popToRoot].contains(hint) && navigation.path.isEmpty)
        let splitView = tab.node { $0.tagName == "NavigationSplitView" }
        #expect(splitView?.shownColumn == (hint == .push ? .detail : .sidebar))
        await tab.close()
    }
}
#endif
