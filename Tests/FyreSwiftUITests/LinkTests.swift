#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A tap on a link goes to the page, as one on a button. The engine then follows the link, if no script stops it.
/// `FyreTCKTests` checks what comes back from the engine.
@MainActor
@Suite("Links", .oneAtATime)
struct LinkTests {
    /// What the client has given to the browser.
    @MainActor
    private final class Browser {
        var opened: [String] = []

        var action: OpenURLAction {
            OpenURLAction { url in
                self.opened.append(url.absoluteString)
                return .handled
            }
        }
    }

    /// Notes which row of a list the user sees marked from now on, and -1 for none. The list itself does not say that.
    @MainActor
    private final class MarkedRows {
        private(set) var all: [Int] = []
        private nonisolated(unsafe) var observer: CFRunLoopObserver?

        init(of table: NSTableView) {
            // The end of each turn, after the window has been drawn.
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self, weak table] _, _ in
                MainActor.assumeIsolated {
                    if let self, let table, self.all.last != table.selectedRow { self.all.append(table.selectedRow) }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        deinit { observer.map(CFRunLoopObserverInvalidate) }
    }

    private let browser = Browser()

    /// The engine of this page only remembers what it hears.
    private func show(_ content: String) async throws -> TestTab {
        // A window that is not active only lets a click through to a link in a text with this.
        try await TestTab(.plain("<VStack>\(content)</VStack>")) { [browser] in
            AnyView($0.allowsWindowActivationEvents().environment(\.openURL, browser.action))
        }
    }

    /// Clicks an element, `part` of its width from the left.
    private func click(_ id: String, at part: Double = 0.5, in tab: TestTab) async throws {
        let node = try #require(tab.node { $0.explicitID == id })
        tab.session.receiveMeasurementRequest(.untilStopped)
        let box = try #require(await waitUntilStill { tab.session.geometry.layoutBox(for: node.id) })
        let point = CGRect(x: box.x + box.width * part - 1, y: box.y, width: 2, height: box.height)
            .offsetBy(dx: tab.session.originInWindow.x, dy: tab.session.originInWindow.y)
        // A list only sees that the button goes up if that comes while it waits.
        let window = tab.window.window
        let release = Timer(timeInterval: 0.1, repeats: false) { _ in
            MainActor.assumeIsolated {
                NSEvent.mouseEvent(
                    with: .leftMouseUp, location: NSPoint(x: point.midX, y: window.frame.height - point.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: 0
                ).map { NSApplication.shared.postEvent($0, atStart: false) }
            }
        }
        RunLoop.main.add(release, forMode: .eventTracking)
        tab.window.click(global: point)
        release.invalidate()
    }

    @Test("The page hears a tap on every link, and the client opens nothing by itself", arguments: [
        #"<NavigationLink id="link" destination="/orders">My orders</NavigationLink>"#,
        #"<NavigationLink id="link" destination="https://news.example/">Today</NavigationLink>"#,
        // Only the page knows where these lead.
        #"<NavigationLink id="link" value="5">Order 5</NavigationLink>"#,
        #"<NavigationLink id="link" value="/orders/5">Order 5</NavigationLink>"#,
        #"<NavigationLink id="link">My orders</NavigationLink>"#,
        #"<Link id="link">Press me</Link>"#,
        #"<Link id="link" destination="https://news.example/">Today</Link>"#,
        #"<Link id="link" destination="mailto:help@app.example">Write to us</Link>"#,
        // The engine says why this one leads nowhere.
        #"<Link id="link" destination="javascript:alert(1)">Press me</Link>"#,
        #"<NavigationLink id="link" destination="https://ada@app.example/">My orders</NavigationLink>"#,
    ])
    func tap(link: String) async throws {
        let tab = try await show(link)
        try await click("link", in: tab)
        #expect(await waitUntil { !tab.taps.isEmpty })
        await tab.settle()
        #expect(tab.taps == [tab.node { $0.explicitID == "link" }?.id])
        #expect(tab.host.recordedNavigations.isEmpty && browser.opened.isEmpty)
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("Each link inside of a text is one of its own, also if several lead to the same address")
    func linksInText() async throws {
        let tab = try await show("""
        <Text id="text"><Link id="first" destination="/orders">First link</Link> or \
        <Text><Link id="second" destination="/orders">second link</Link></Text> or \
        <Link id="third" destination="javascript:open()">the third</Link></Text>
        """)
        for (index, part) in [0.1, 0.5, 0.9].enumerated() {
            try await click("text", at: part, in: tab)
            #expect(await waitUntil { tab.taps.count == index + 1 })
        }
        #expect(tab.taps == ["first", "second", "third"].map { id in tab.node { $0.explicitID == id }?.id })
        #expect(tab.host.recordedNavigations.isEmpty && browser.opened.isEmpty)
        await tab.close()
    }

    @Test("A link that is disabled does nothing", arguments: [
        #"<NavigationLink id="link" destination="/orders" disabled="true">My orders</NavigationLink>"#,
        #"<Link id="link" destination="https://news.example/" disabled="true">Today</Link>"#,
        #"<Text id="link"><Link destination="https://news.example/" disabled="true">Today</Link></Text>"#,
    ])
    func disabled(link: String) async throws {
        let tab = try await show("\(link)<Button id=\"after\">After</Button>")
        try await click("link", in: tab)
        try await click("after", in: tab)
        #expect(await waitUntil { !tab.taps.isEmpty })
        #expect(tab.taps == [tab.node { $0.explicitID == "after" }?.id])
        #expect(tab.host.recordedNavigations.isEmpty && browser.opened.isEmpty)
        await tab.close()
    }

    /// SwiftUI's own link in a list does nothing on a second click, and opens its view also if it is disabled.
    @Test("In a list, the page hears each click on a link once, the arrow keys and VoiceOver, and nothing opens by itself", arguments: [
        "<List>§</List>", "<List selection='none'>§</List>", "<List selection='[]'>§</List>",
        "<NavigationSplitView><List template='sidebar'>§</List><Text template='detail'>Letter</Text></NavigationSplitView>",
    ])
    func linksInList(list: String) async throws {
        let links = [
            ("a", "Ada", ""), ("b", "Bob", ""), ("c", "Cem", "disabled='true'"), ("f", "Fay", "style='disabled(true)'"),
            ("d", "Dan", ""), ("e", "Eva", ""),
        ].map { "<NavigationLink id='\($0.0)' destination='/\($0.0)' \($0.2)>\($0.1)</NavigationLink>" }
        // The last two are in one row.
        let rows = links[...3].joined() + "<HStack tag='both'>\(links[4...].joined())</HStack>"
        let tab = try await TestTab(.plain(list.replacing("§", with: rows)))
        func heard() -> [String?] { tab.taps.map { id in tab.node { $0.id == id }?.explicitID } }

        for (count, id) in ["e", "a", "a", "b", "a"].enumerated() {
            try await click(id, in: tab)
            #expect(await waitUntil { heard().count > count })
        }
        tab.window.press(.downArrow)
        #expect(await waitUntil { heard().count > 5 })
        try await click("c", in: tab)
        try await click("f", in: tab)
        let ada = tab.window.accessibilityElements.flatMap(\.all).first { $0.label == "Ada" }
        #expect(ada?.press() == true)
        #expect(await waitUntil { heard().count > 6 })
        await tab.settle()
        #expect(heard() == ["e", "a", "a", "b", "a", "b", "a"])
        #expect(tab.session.navigation.path.isEmpty && tab.stackItems.isEmpty)
        await tab.close()
    }

    @Test("In a list, the user selects a <DisclosureGroup> without following a link in it")
    func linksInDisclosureGroup() async throws {
        let tab = try await TestTab(.plain("""
        <List id="list" selection="none">
            <DisclosureGroup tag="folder" isExpanded="true">
                <Text template="label">Folder</Text>
                <NavigationLink id="a" destination="/a">Ada</NavigationLink><NavigationLink id="b" destination="/b">Bob</NavigationLink>
            </DisclosureGroup>
        </List>
        """))
        let table = try #require(await waitUntil { tab.window.all(NSTableView.self).first?.numberOfRows == 3 }
            ? tab.window.all(NSTableView.self).first : nil)
        for (row, value) in ["folder", "a", "b"].enumerated() {
            table.selectRowIndexes([row], byExtendingSelection: false)
            #expect(await waitUntil { tab.node { $0.explicitID == "list" }?.selectedValues == [value] && tab.taps.count == row })
        }
        #expect(tab.taps.map { id in tab.node { $0.id == id }?.explicitID } == ["a", "b"])
        await tab.close()
    }

    @Test("In a sidebar, the row of a link stays selected on the next page, until the user comes back")
    func selectedRow() async throws {
        let page = TestTab.Markup.plain("""
        <NavigationSplitView>
            <List template="sidebar">
                <NavigationLink id="a" destination="/a">Ada</NavigationLink><NavigationLink id="b" destination="/b">Bob</NavigationLink>
                <NavigationLink id="news" destination="https://news.example/">News</NavigationLink>
            </List>
            <Text template="detail">Letter</Text>
        </NavigationSplitView>
        """)
        let tab = try await TestTab(page)
        let table = try #require(tab.window.all(NSTableView.self).first)
        try await click("b", in: tab)
        #expect(await waitUntil { tab.taps.count == 1 && table.selectedRow == 1 })
        let marked = MarkedRows(of: table)
        try tab.show(page, key: "b", index: 1, source: tab.taps.first)
        #expect(await waitUntil { tab.shows("b") })
        await tab.settle()
        #expect(marked.all == [1])

        // Another website opens in the browser, but not with the arrow keys.
        try await click("news", in: tab)
        #expect(await waitUntil { tab.taps.count == 2 && table.selectedRow == 1 })
        tab.window.press(.downArrow)
        #expect(await waitUntil { table.selectedRow == 2 })
        tab.window.press(.upArrow)
        #expect(await waitUntil { tab.taps.count == 3 })
        #expect(tab.taps.map { id in tab.node { $0.id == id }?.explicitID }.dropFirst() == ["news", "b"])

        try tab.show(page, key: "home", index: 0)
        #expect(await waitUntil { tab.shows("home") && table.selectedRow == -1 })
        await tab.close()
    }

    /// The next page has new links, and SwiftUI on macOS 26 crashes if the list asks one that is gone (#427).
    @Test("In a sidebar, the server can mark the link of its page, and no page comes without a marked row", arguments: [
        ("b", [1]), ("news", [2]), ("", []), (#"["b"]"#, [1]), (#"["a", "b"]"#, [0, 1]), ("[]", []),
    ] as [(String, IndexSet)])
    func rowMarkedByServer(selection: String, rows: IndexSet) async throws {
        func page(_ selection: String) -> TestTab.Markup {
            .plain("""
            <NavigationSplitView>
                <List template="sidebar" selection='\(selection)'>
                    <NavigationLink id="a" destination="/a">Ada</NavigationLink><NavigationLink id="b" destination="/b">Bob</NavigationLink>
                    <NavigationLink id="news" destination="https://news.example/">News</NavigationLink>
                </List>
                <Text template="detail">Letter</Text>
            </NavigationSplitView>
            """)
        }
        let first = page(selection.hasPrefix("[") ? #"["a"]"# : "a")
        let tab = try await TestTab(first)
        let table = try #require(tab.window.all(NSTableView.self).first)
        #expect(await waitUntil { table.selectedRow == 0 })
        let marked = MarkedRows(of: table)
        #expect(await waitUntil { marked.all == [0] })
        for (key, isNext) in [("one", true), ("two", false), ("three", true)] {
            try tab.show(isNext ? page(selection) : first, key: key, index: 0, hint: .replace)
            #expect(await waitUntil { tab.shows(key) && table.selectedRowIndexes == (isNext ? rows : [0]) })
        }
        await tab.settle()
        let next = rows.first ?? -1
        #expect(marked.all == (next == 0 ? [0] : [0, next, 0, next]))
        // Nobody has clicked anything.
        #expect(tab.taps.isEmpty)
        await tab.close()
    }

    @Test("In a list, a link opens the view inside of it once more after the way back")
    func viewInLink() async throws {
        let tab = try await TestTab(.stack("""
        <List><NavigationLink id="link">Ada<Text template="destination">Letter</Text></NavigationLink></List>
        """))
        for _ in 1...2 {
            try await click("link", in: tab)
            #expect(await waitUntil { tab.stackItems.count == 1 && tab.window.backItem != nil })
            await tab.settle()
            try await tab.window.pressBack()
            #expect(await waitUntil { tab.stackItems.isEmpty && tab.window.backItem == nil })
            await tab.settle()
        }
        #expect(tab.taps.isEmpty)
        await tab.close()
    }

    @Test("A link in Markdown has no element, so the client opens it in the browser")
    func markdown() async throws {
        let tab = try await show(#"<Text id="text" markdown="[Today](https://news.example/today)" />"#)
        try await click("text", in: tab)
        #expect(await waitUntil { browser.opened == ["https://news.example/today"] })
        #expect(tab.taps.isEmpty)
        await tab.close()
    }

    @Test("The page of a link opens in the stack with the link, also if a router needs a while and the user goes on somewhere else")
    func stackOfLink() async throws {
        func page(_ mail: String, _ settings: String) -> TestTab.Markup {
            .plain("""
            <HStack>
                <NavigationStack id="mail">\(mail)</NavigationStack>
                <NavigationStack id="settings">\(settings)</NavigationStack>
            </HStack>
            """)
        }
        let button = #"<Button id="sound">Sound</Button>"#
        let tab = try await TestTab(page(#"<NavigationLink id="link" destination="/letter">Letter</NavigationLink>"#, button))
        let link = try #require(tab.node { $0.explicitID == "link" }), sound = try #require(tab.node { $0.explicitID == "sound" })
        let mail = try #require(tab.node { $0.explicitID == "mail" })
        #expect(await tab.window.click(link.id, in: tab.session))
        #expect(await tab.window.click(sound.id, in: tab.session))
        #expect(await waitUntil { tab.taps == [link.id, sound.id] })

        try tab.show(page("<Text>Dear Ada</Text>", button), key: "letter", index: 1, source: link.id)
        #expect(await waitUntil { tab.session.navigation.activeCommittedEntryKey == "letter" })
        #expect(tab.session.navigation.innerStack(mail.viewID)?.path.map(\.entryKey) == ["letter"])
        #expect(tab.session.navigation.path.isEmpty)
        await tab.close()
    }

    @Test("As in SwiftUI, a link in a column shows its page in the next one, and a link in a stack pushes it there", arguments: [
        ("<List template='sidebar'>§</List><Text template='detail'>Letter</Text>", NavigationSplitViewColumn.detail),
        ("<List template='sidebar'>§</List><Text template='content'>Box</Text><Text template='detail'>Letter</Text>", .content),
        ("<Text template='sidebar'>Boxes</Text><List template='content'>§</List><Text template='detail'>Letter</Text>", .detail),
        ("<List>§</List><Text>Letter</Text>", .detail),
        ("<List>§</List><Text>Box</Text><Text>Letter</Text>", .content),
        ("<NavigationStack template='sidebar'><List>§</List></NavigationStack><Text template='detail'>Letter</Text>", nil),
    ] as [(String, NavigationSplitViewColumn?)])
    func column(columns: String, next: NavigationSplitViewColumn?) async throws {
        let link = #"<NavigationLink id="link" destination="/letter">Ada</NavigationLink>"#
        let page = TestTab.Markup.plain("<NavigationSplitView>\(columns.replacing("§", with: link))</NavigationSplitView>")
        let tab = try await TestTab(page)
        func splitView() -> FyreNode? { tab.node { $0.tagName == "NavigationSplitView" } }
        #expect(splitView()?.shownColumn == .sidebar)

        try tab.show(page, key: "letter", index: 1, source: tab.node { $0.explicitID == "link" }?.id)
        #expect(await waitUntil { tab.session.navigation.activeCommittedEntryKey == "letter" })
        // On a Mac, all columns are there anyway. An iPhone goes to this one.
        #expect(splitView()?.shownColumn == next ?? .sidebar)
        #expect(tab.session.navigation.path.isEmpty)
        #expect(tab.session.navigation.innerStacks.contains { !$0.path.isEmpty } == (next == nil))
        await tab.close()
    }

    @Test("After a link, a small screen shows the column that the next page asks for, if it is another one than before", arguments: [
        (nil, NavigationSplitViewColumn.detail), ("sidebar", .detail), ("content", .content),
    ] as [(String?, NavigationSplitViewColumn)])
    func preferredColumn(next: String?, shown: NavigationSplitViewColumn) async throws {
        func page(_ column: String?) -> TestTab.Markup {
            .plain("""
            <NavigationSplitView \(column.map { "preferredCompactColumn='\($0)'" } ?? "")>
                <NavigationLink id="link" template="sidebar" destination="/letter">Ada</NavigationLink>
                <Text template="detail">Letter</Text>
            </NavigationSplitView>
            """)
        }
        let tab = try await TestTab(page("sidebar"))
        try tab.show(page(next), key: "letter", index: 1, source: tab.node { $0.explicitID == "link" }?.id)
        #expect(await waitUntil { tab.session.navigation.activeCommittedEntryKey == "letter" })
        #expect(tab.node { $0.tagName == "NavigationSplitView" }?.shownColumn == shown)
        await tab.close()
    }

    @Test("A page slides in after a tap on a navigation link, and a link opens the browser once")
    func wholeWay() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <VStack>
            <NavigationLink id="orders" destination="orders">My orders</NavigationLink>
            <Link id="help" destination="/help">Help</Link>
        </VStack>
        """)
        host.registerRoute("/orders", vml: "<Text>Two orders</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session).environment(\.openURL, browser.action), size: CGSize(width: 320, height: 400))
        let nodes = try #require(session.store.root).all { $0.explicitID != nil }
        #expect(await window.click(try #require(nodes.last).id, in: session))
        // The browser also opens the pages of the app's own site.
        #expect(await waitUntil { browser.opened == ["https://app.example/help"] })
        #expect(await window.click(try #require(nodes.first).id, in: session))
        #expect(await waitUntil { session.url?.path() == "/orders" })
        #expect(session.navigation.path.map(\.url.path) == ["/orders"])
        #expect(browser.opened.count == 1 && session.canGoBack)
        window.close()
        await engine.shutdown()
    }
}
#endif
