#if !os(watchOS)
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Pages that start with tabs, with columns or with nothing of the kind, next to the same app in SwiftUI.
@MainActor
@Suite("Navigation containers", .oneAtATime)
struct NavigationContainerTests {
    private let size = CGSize(width: 400, height: 600)
    /// The glass of tabs and sidebars changes once more when everything else is finished.
    private let patience = Duration.seconds(1)

    #if !os(tvOS)
    // On an Apple TV, tabs and sidebars show where the focus is, and nothing has it in the window of a test.
    @Test("A page of tabs has one bar, at the place where SwiftUI has it")
    func tabs() async throws {
        try await expectMatch(Self.tabsPage, size: size, patience: patience) {
            TabView(selection: .constant("a")) {
                Tab("One", systemImage: "house", value: "a") {
                    NavigationStack {
                        List { Text("First") }.navigationTitle("One")
                    }
                }
                Tab("Two", systemImage: "gear", value: "b") {
                    NavigationStack {
                        List { Text("Second") }.navigationTitle("Two")
                    }
                }
            }
        }
    }

    @Test("A page of tabs without stacks has no bar")
    func tabsWithoutStacks() async throws {
        try await expectMatch("""
        <TabView>
            <Tab title="One" systemImage="house" value="a"><List><Text>First</Text></List></Tab>
            <Tab title="Two" systemImage="gear" value="b"><List><Text>Second</Text></List></Tab>
        </TabView>
        """, size: size, patience: patience) {
            TabView(selection: .constant("a")) {
                Tab("One", systemImage: "house", value: "a") { List { Text("First") } }
                Tab("Two", systemImage: "gear", value: "b") { List { Text("Second") } }
            }
        }
    }

    @Test("What is next to the tabs of a page is above them, as in SwiftUI")
    func textAboveTabs() async throws {
        try await expectMatch("""
        <Text>Offline</Text>
        <TabView><Tab title="One" systemImage="house" value="a"><List><Text>First</Text></List></Tab></TabView>
        """, size: size, patience: patience) {
            VStack {
                Text("Offline")
                TabView(selection: .constant("a")) { Tab("One", systemImage: "house", value: "a") { List { Text("First") } } }
            }
        }
    }

    #if os(iOS)
    /// UIKit ends an app that gives it one name twice. On iOS 26, SwiftUI also gives the name of a section to a tab without one,
    /// and since iOS 27 a number.
    @Test("A page can use a customizationID twice", arguments: [
        ["same", "same", "one"], ["a", "one", "one"], ["a", "", "one"], ["", "b", "one"] + (0...30).map(String.init),
    ])
    func doubledCustomizationID(names: [String]) async throws {
        func style(_ name: String) -> String { name.isEmpty ? "" : "customizationID('\(name)')" }
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <TabView style="tabViewStyle(.sidebarAdaptable)">
            <Tab title="A" value="a" style="\(style(names[0]))"><Text>One</Text></Tab>
            <Tab title="B" value="b" style="\(style(names[1]))"><Text>Two</Text></Tab>
            <TabSection header="More" style="\(style(names[2]))">
                <Tab title="C" value="c" style="\(style(names[1]))"><Text>Three</Text></Tab>
            </TabSection>
            \(names.dropFirst(3).map { "<Tab title='\($0)' value='\($0)' style=\"\(style($0))\" />" }.joined())
        </TabView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 900, height: 600))
        defer { window.close() }
        func tabs(in controller: UIViewController?) -> UITabBarController? {
            controller as? UITabBarController ?? controller?.children.lazy.compactMap { tabs(in: $0) }.first
        }
        let hasTabs = await waitUntil { tabs(in: window.window.rootViewController) != nil }
        #expect(hasTabs)
        tabs(in: window.window.rootViewController)?.sidebar.isHidden = false
        let drawing = await settledDrawing(patience: patience) { window.draw() }
        #expect(drawing?.isBlank == false)
        await engine.shutdown()
    }
    #endif

    @Test("A prominent tab looks like one in SwiftUI")
    func prominentTab() async throws {
        // SwiftUI has this role from version 27 on.
        guard #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) else { return }
        try await expectMatch("""
        <TabView selection="mail">
            <Tab title="Mail" systemImage="envelope" value="mail"><Text>Letters</Text></Tab>
            <Tab title="Write" systemImage="square.and.pencil" value="write" role="prominent"><Text>New</Text></Tab>
        </TabView>
        """, size: size, patience: patience) {
            TabView(selection: .constant("mail")) {
                Tab("Mail", systemImage: "envelope", value: "mail") { Text("Letters") }
                Tab("Write", systemImage: "square.and.pencil", value: "write", role: .prominent) { Text("New") }
            }
        }
    }

    /// In SwiftUI, what is around a stack has no place in its bar. But a form around the whole page is in the stack of the client.
    @Test("The buttons of a form are in the bar of the page, also if the form is around its stack")
    func formAroundStack() async throws {
        try await expectMatch("""
        <WebForm action="/orders" method="post" style="toolbar(content: :actions)">
            <NavigationStack><List style='navigationTitle("Order")'><Text>Tea</Text></List></NavigationStack>
            <ToolbarItem template="actions" placement="primaryAction"><Button type="submit">Send</Button></ToolbarItem>
        </WebForm>
        """, size: size, patience: patience) {
            NavigationStack {
                List { Text("Tea") }.navigationTitle("Order").toolbar {
                    ToolbarItem(placement: .primaryAction) { Button("Send") {} }
                }
            }
        }
    }

    @Test("A page of columns looks like the same columns in SwiftUI")
    func columns() async throws {
        try await expectMatch("""
        <NavigationSplitView>
            <List template="sidebar" style='navigationTitle("Boxes")'><Text>Inbox</Text></List>
            <NavigationStack template="detail"><Text style='navigationTitle("Letter")'>Hello</Text></NavigationStack>
        </NavigationSplitView>
        """, size: CGSize(width: 900, height: 600), patience: patience) {
            // The element always has this binding, and with one, SwiftUI does not show the sidebar at first on some devices.
            NavigationSplitView(columnVisibility: .constant(.automatic)) {
                List { Text("Inbox") }.navigationTitle("Boxes")
            } detail: {
                NavigationStack { Text("Hello").navigationTitle("Letter") }
            }
        }
    }

    @Test("A small screen shows the column that the page prefers", arguments: ["sidebar", "content", "detail"])
    func preferredCompactColumn(name: String) async throws {
        let columns: [String: NavigationSplitViewColumn] = ["sidebar": .sidebar, "content": .content, "detail": .detail]
        let column = try #require(columns[name])
        try await expectMatch("""
        <NavigationSplitView preferredCompactColumn="\(name)">
            <Text template="sidebar">Boxes</Text><Text template="content">Letters</Text><Text template="detail">Letter</Text>
        </NavigationSplitView>
        """, size: CGSize(width: 900, height: 600), patience: patience) {
            StockColumns(column: column)
        }
    }

    @Test("What shows nothing is neither a column nor a tab")
    func invisibleElementsInContainers() async throws {
        try await expectMatch("""
        <NavigationSplitView>
            <style>Label { bold(); }</style>
            <List style='navigationTitle("Boxes")'><Text>Inbox</Text></List>
            <script>1</script>
            <Text>Choose something</Text>
        </NavigationSplitView>
        """, size: CGSize(width: 900, height: 600), patience: patience) {
            NavigationSplitView(columnVisibility: .constant(.automatic)) {
                List { Text("Inbox") }.navigationTitle("Boxes")
            } detail: {
                Text("Choose something")
            }
        }
        try await expectMatch("""
        <TabView>
            <script>1</script>
            <Text style="tabItem(:label)">First<Text template="label">One</Text></Text>
        </TabView>
        """, size: size, patience: patience) {
            TabView(selection: .constant("a")) { Text("First").tabItem { Text("One") }.tag("a") }
        }
    }
    #endif

    @Test("A first page without a stack has no bar")
    func plainPage() async throws {
        try await expectMatch("<List><Text>First</Text></List>", size: size) {
            List { Text("First") }
        }
    }

    /// `expectMatch` leaves out the space that a device keeps clear for its bars.
    @Test("One element that fills the page goes on below the bars, as in SwiftUI")
    func elementsThatFillThePage() async throws {
        let texts = ForEach(0..<40) { Text("Row \($0)") }
        let rows = (0..<40).map { "<Text>Row \($0)</Text>" }.joined()
        try await expectSameScreen("<List>\(rows)</List>") { List { texts } }
        try await expectSameScreen("<ScrollView><VStack>\(rows)</VStack></ScrollView>") { ScrollView { VStack { texts } } }
        try await expectSameScreen("<Form>\(rows)</Form>") { Form { texts } }
        try await expectSameScreen("<Color name='red' />") { Color.red }
        try await expectSameScreen("<Color name='red' style='ignoresSafeArea()' />") { Color.red.ignoresSafeArea() }
    }

    @Test("A page that covers the tabs has the bar and the back button of SwiftUI")
    func pageAboveTabs() async throws {
        let expected = try await drawing(size: size) { isPushed in
            NavigationStack {
                Text("Tabs").navigationTitle("Tabs").navigationDestination(isPresented: isPushed) { Self.letter }
            }
        }
        let actual = try await drawing(size: size, from: Self.tabsPage) { $0 }
        expect(actual, toLookLike: expected)
    }

    @Test("The page below looks as before when the user comes back from a page of tabs")
    func backFromTabs() async throws {
        let session = try await openTab(with: "<List><Text>Log In</Text></List>", then: Self.tabsPage)
        let window = HostedWindow(FyreView(session: session), size: size)
        let before = try #require(await settledDrawing { shown(in: window, size: size) })
        session.navigate(to: Self.nextURL, presentationHint: .push)
        #expect(await waitUntil { shown(in: window, size: size) != before })
        _ = await settledDrawing { shown(in: window, size: size) }
        session.pressBackButton()
        #expect(await waitUntil { session.isBackOnFirstPage })
        let after = try #require(await settledDrawing(expected: before) { shown(in: window, size: size) })
        expect(after, toLookLike: before)
        window.close()
        await session.engine.shutdown()
    }

    @Test("An app can show a FyreView anywhere, and the next page looks as in SwiftUI", arguments: PlaceInApp.allCases)
    func pageInApp(place: PlaceInApp) async throws {
        let size = CGSize(width: 500, height: 240)
        let expected = try await drawing(size: size) { isPushed in
            AppScreens(place: place == .column ? .stackInColumn : place) {
                List { Text("Letters") }.navigationDestination(isPresented: isPushed) { Self.letter }
            }
        }
        let page = "<NavigationStack><List><Text>Letters</Text></List></NavigationStack>"
        let actual = try await drawing(size: size, from: page) { view in AppScreens(place: place) { view } }
        expect(actual, toLookLike: expected)
    }

    @Test("The next page with several elements looks as in a VStack")
    func severalElementsOnNextPage() async throws {
        let expected = try await drawing(size: size) { isPushed in
            NavigationStack {
                Text("First").navigationDestination(isPresented: isPushed) {
                    VStack {
                        Text("Hello")
                        List { Text("Row") }
                    }
                }
            }
        }
        let next = "<Text>Hello</Text><List><Text>Row</Text></List>"
        let actual = try await drawing(size: size, from: "<Text>First</Text>", to: next) { $0 }
        expect(actual, toLookLike: expected)
    }

    @Test("A view that a link opens gets the look of texts and controls from around the stack, as in SwiftUI, and nothing else")
    func viewOfLink() async throws {
        let expected = try await drawing(size: size) { isPushed in
            NavigationStack {
                // On macOS 26, a stack is as large as its page, and where the next one stands depends on the height of this one.
                Text("First").padding(30).navigationDestination(isPresented: isPushed) {
                    VStack {
                        Text("Text")
                        Button("Button") {}
                        Label("Label", systemImage: "star")
                    }
                }
            }
            .underline().buttonStyle(.plain).labelStyle(.iconOnly)
        }
        let session = try await openTab(with: """
        <NavigationStack style="underline().buttonStyle(.plain).labelStyle(.iconOnly).padding(30).background(.yellow)">
            <NavigationLink id="link">
                <Text>First</Text>
                <VStack template="destination">
                    <Text>Text</Text>
                    <Button>Button</Button>
                    <Label systemImage="star">Label</Label>
                </VStack>
            </NavigationLink>
        </NavigationStack>
        """, then: "")
        let window = HostedWindow(FyreView(session: session), size: size)
        let actual = try await drawing(in: window, size: size) { session.openLink("link") }
        expect(actual, toLookLike: expected)
        await session.engine.shutdown()
    }

    /// Where a link looks another way.
    enum PlaceOfLinks: String, CaseIterable {
        case list = "List", form = "Form", stack = "VStack"

        @ViewBuilder
        func view(@ViewBuilder of links: () -> some View) -> some View {
            switch self {
            case .list: List { links() }
            case .form: Form { links() }
            case .stack: VStack { links() }
            }
        }
    }

    @Test("A link looks as in SwiftUI, with its arrow, and one that slides nothing in has none", arguments: PlaceOfLinks.allCases)
    func links(place: PlaceOfLinks) async throws {
        try await expectMatch("""
        <NavigationStack><\(place.rawValue)>
            <NavigationLink destination="/orders">Orders</NavigationLink>
            <NavigationLink value="5"><Label systemImage="cart">Order 5</Label></NavigationLink>
            <NavigationLink destination="orders/6" disabled="true">Order 6</NavigationLink>
            <NavigationLink destination="/help" style="navigationLinkIndicatorVisibility(.hidden)">Help</NavigationLink>
            <NavigationLink destination="#prices">Prices</NavigationLink>
            <NavigationLink destination="https://news.example/">News</NavigationLink>
            <NavigationLink destination="#end" style="navigationLinkIndicatorVisibility(.visible)">The end</NavigationLink>
        </\(place.rawValue)></NavigationStack>
        """, size: size) {
            NavigationStack {
                place.view {
                    NavigationLink("Orders", value: 1)
                    NavigationLink(value: 2) { Label("Order 5", systemImage: "cart") }
                    NavigationLink("Order 6", value: 3).disabled(true)
                    NavigationLink("Help", value: 4).navigationLinkIndicatorVisibility(.hidden)
                    NavigationLink("Prices", value: 5).navigationLinkIndicatorVisibility(.hidden)
                    NavigationLink("News", value: 6).navigationLinkIndicatorVisibility(.hidden)
                    NavigationLink("The end", value: 7).navigationLinkIndicatorVisibility(.visible)
                }
            }
        }
    }

    #if os(iOS)
    /// What comes of a tap on a link, if no page slides in.
    enum EndOfClick: CaseIterable {
        case stopped, noAddress, wrongAddress, website, placeOnPage, file, noPage

        var link: String {
            switch self {
            case .stopped: "destination='/orders'"
            case .noAddress: "value='5'"
            case .wrongAddress: "destination='javascript:alert(1)'"
            case .website: "destination='https://news.example/'"
            case .placeOnPage: "destination='#there'"
            case .file: "destination='/report'"
            case .noPage: "destination='/nothing'"
            }
        }
    }

    private func host(link: String) -> LocalVMLMockHost {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <NavigationStack><List><NavigationLink \(link)>Orders</NavigationLink><Text id="there">The end</Text></List></NavigationStack>
        """)
        host.registerRoute("/orders", vml: "<Text>All orders</Text>")
        host.registerDynamicRoute("/nothing") { _ in FyreRouteResponse(status: 204) }
        host.registerDynamicRoute("/report") { _ in
            FyreRouteResponse(contentType: "application/pdf", headers: ["Content-Disposition": "attachment; filename=\"report.pdf\""], body: Data("PDF".utf8))
        }
        return host
    }

    /// Shows the page of `host`. No browser opens, and nobody gets a file.
    private func show(_ host: LocalVMLMockHost) async throws -> (session: FyreTabSession, window: HostedWindow<some View>) {
        let engine = FyreEngine(host: host)
        engine.onFile = { _ in .refuse }
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session).environment(\.openURL, OpenURLAction { _ in .handled }), size: size)
        #expect(await waitUntil { session.hasRenderedBody && window.hasAppeared })
        return (session, window)
    }

    @Test("Whatever comes of a tap on a link in a list, the row is free again", arguments: EndOfClick.allCases)
    func tappedRow(end: EndOfClick) async throws {
        let host = host(link: end.link)
        let clicks = Mutex(0)
        host.onClicks(areStopped: end == .stopped) { _ in clicks.withLock { $0 += 1 } }
        let (session, window) = try await show(host)
        defer { window.close() }
        for count in 1...2 {
            window.selectRow(0)
            #expect(await waitUntil { clicks.withLock(\.self) == count && !window.hasSelectedRow && !session.showsNextPage })
        }
        await session.engine.shutdown()
    }

    /// In SwiftUI, a row stays pressed until the next page begins to slide in. Until a script is done, nobody knows whether one does. Here, the
    /// test plays the engine, so it decides when the click is over.
    @Test("The row of a link in a list stays pressed until the click is over")
    func pressedRow() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        func element(_ id: FyreNodeID, _ name: String, _ child: FyreSubtreeNode, attributes: [String: String] = [:]) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: name, attributes: attributes, children: [child])
        }
        let link = element(4, "NavigationLink", FyreSubtreeNode(id: 5, kind: .text, textValue: "Orders"), attributes: ["destination": "/orders"])
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [element(2, "NavigationStack", element(3, "List", link))])),
        ])
        let window = HostedWindow(FyreView(session: session), size: size)
        defer { window.close() }
        #expect(await waitUntil { session.hasRenderedBody && window.hasAppeared })
        window.selectRow(0)
        #expect(await waitUntil { host.recordedInputs.contains { $0.event == .activate(nodeID: link.id) } })
        // By itself, the client would let go of the row within some hundredths of a second.
        // swiftlint:disable:next fixed_wait
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.hasSelectedRow)
        host.emitClickEnd(tabID: session.id, nodeID: link.id)
        #expect(await waitUntil { !window.hasSelectedRow })
        await engine.shutdown()
    }
    #endif

    #if !os(tvOS)
    @Test("A link in a column looks as in SwiftUI")
    func linksInColumn() async throws {
        try await expectMatch("""
        <NavigationSplitView>
            <List template="sidebar">
                <NavigationLink destination="/inbox">Inbox</NavigationLink>
                <NavigationLink destination="/sent"><Label systemImage="paperplane">Sent</Label></NavigationLink>
            </List>
            <Text template="detail">Letter</Text>
        </NavigationSplitView>
        """, size: CGSize(width: 900, height: 600), patience: patience) {
            NavigationSplitView(columnVisibility: .constant(.automatic)) {
                List {
                    NavigationLink("Inbox", value: 1)
                    NavigationLink(value: 2) { Label("Sent", systemImage: "paperplane") }
                }
            } detail: {
                Text("Letter")
            }
        }
    }

    @Test("Without a stack around it, a link looks like a button, because SwiftUI turns its own off there")
    func linkWithoutStack() async throws {
        try await expectMatch("""
        <TabView>
            <Tab title="One" systemImage="house" value="a">
                <List><NavigationLink destination="/orders">Orders</NavigationLink></List>
            </Tab>
        </TabView>
        """, size: size, patience: patience) {
            TabView(selection: .constant("a")) {
                Tab("One", systemImage: "house", value: "a") { List { Button("Orders") {} } }
            }
        }
    }
    #endif

    @Test("Several elements at the top of a page are one below the other, wherever an app shows it", arguments: PlaceInApp.allCases)
    func severalElementsInApp(place: PlaceInApp) async throws {
        let size = CGSize(width: 500, height: 240)
        let window = HostedWindow(AppScreens(place: place == .column ? .stackInColumn : place) {
            VStack {
                Text("Hello")
                Text("World")
            }
        }, size: size)
        let expected = try #require(await settledDrawing(patience: patience) { shown(in: window, size: size) })
        window.close()

        let session = try await openTab(with: "<Text>Hello</Text><Text>World</Text>", then: "")
        let page = HostedWindow(AppScreens(place: place) { FyreView(session: session) }, size: size)
        let actual = try #require(await settledDrawing(expected: expected) { shown(in: page, size: size) })
        expect(actual, toLookLike: expected)
        page.close()
        await session.engine.shutdown()
    }

    @Test("When the first page leaves memory, the page in front keeps its views", arguments: [
        "<Text>First</Text>", "<NavigationStack><Text>First</Text></NavigationStack>",
        "<Text>First</Text><NavigationStack><Text>Second</Text></NavigationStack>",
        "<TabView><Tab title='One' systemImage='house'><Text>First</Text></Tab></TabView>",
        "<NavigationSplitView><Text>First</Text><Text>Second</Text></NavigationSplitView>",
        "<NavigationLink id='link'><Text>First</Text><Text template='destination'>Between</Text></NavigationLink>",
    ])
    func pageInFrontStays(first: String) async throws {
        let count = Count()
        let host = LocalVMLMockHost()
        host.registerRoute("/first", vml: first)
        host.registerRoute(Self.nextURL.path, vml: "<NavigationStack><Counted /></NavigationStack>")
        let registry = FyreElementRegistry.standard()
        registry.registerView("Counted") { _ in count.view }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/first"))
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { window.hasAppeared })
        if first.contains("destination") {
            session.openLink("link")
            #expect(await waitUntil { session.showsNextPage })
            _ = await settledDrawing(patience: patience) { shown(in: window, size: size) }
        }
        session.navigate(to: Self.nextURL, presentationHint: .push)
        #expect(await waitUntil { session.showsNextPage && count.value == 1 })
        _ = await settledDrawing(patience: patience) { shown(in: window, size: size) }

        session.loseCoveredPages()
        _ = await settledDrawing(patience: patience) { shown(in: window, size: size) }
        #expect(count.value == 1)
        window.close()
        await engine.shutdown()
    }

    /// Compares a page that is in a stack with a title with the same view in SwiftUI, from the top of the screen to its end.
    private func expectSameScreen(_ page: String, @ViewBuilder expected: () -> some View) async throws {
        #if os(iOS) || os(tvOS)
        let size = CGSize(width: 400, height: sceneOfApp.screen.bounds.height)
        #endif
        let view = HostedWindow(NavigationStack { expected().navigationTitle("Title") }, size: size)
        let expected = try #require(await settledDrawing(patience: patience) { shown(in: view, size: size) })
        view.close()

        let stack = "<NavigationStack style='navigationTitle(\"Title\")'>\(page)</NavigationStack>"
        let session = try await openTab(with: stack, then: "")
        let window = HostedWindow(FyreView(session: session), size: size)
        let actual = try #require(await settledDrawing(expected: expected) { shown(in: window, size: size) })
        window.close()
        expect(actual, toLookLike: expected)
        await session.engine.shutdown()
    }

    // MARK: - Pages that open while the user looks

    private static let nextURL = URL(string: "https://fyre.local/next")!
    private static let letterPage = #"<List style='navigationTitle("Letter")'><Text>Hello</Text></List>"#
    private static var letter: some View { List { Text("Hello") }.navigationTitle("Letter") }

    private func openTab(with page: String, then next: String) async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        host.registerRoute("/first", vml: page)
        host.registerRoute(Self.nextURL.path, vml: next)
        let session = try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/first"))
        #expect(await waitUntil { session.hasRenderedBody })
        return session
    }

    /// The next page of a tab of the client that first shows `page`, in an app around the `FyreView`.
    private func drawing(
        size: CGSize, from page: String, to next: String = Self.letterPage, in app: (FyreView) -> some View
    ) async throws -> Drawing {
        let session = try await openTab(with: page, then: next)
        let window = HostedWindow(app(FyreView(session: session)), size: size)
        let drawing = try await drawing(in: window, size: size) { session.navigate(to: Self.nextURL, presentationHint: .push) }
        await session.engine.shutdown()
        return drawing
    }

    /// The same in SwiftUI, which opens the letter when the binding becomes `true`.
    private func drawing(size: CGSize, of app: @escaping (Binding<Bool>) -> some View) async throws -> Drawing {
        let push = Push()
        let window = HostedWindow(PushView(push: push, content: app), size: size)
        return try await drawing(in: window, size: size) { push.isPushed = true }
    }

    private func drawing(
        in window: HostedWindow<some View>, size: CGSize, after open: () -> Void
    ) async throws -> Drawing {
        defer { window.close() }
        let first = try #require(await settledDrawing { shown(in: window, size: size) })
        open()
        #expect(await waitUntil { shown(in: window, size: size) != first })
        return try #require(await settledDrawing(patience: patience) { shown(in: window, size: size) })
    }

    private func shown(in window: HostedWindow<some View>, size: CGSize) -> Drawing? {
        #if os(macOS)
        // A bar that comes makes the window larger.
        window.window.setContentSize(size)
        #elseif os(tvOS)
        // Otherwise a button gets the focus, and grows.
        window.window.isUserInteractionEnabled = false
        #endif
        return window.hasAppeared ? window.draw() : nil
    }

    private func expect(_ drawing: Drawing, toLookLike expected: Drawing, sourceLocation: SourceLocation = #_sourceLocation) {
        guard !drawing.looksLike(expected) else { return }
        Issue.record("The drawings differ by \(drawing.difference(from: expected))", sourceLocation: sourceLocation)
        for (name, drawing) in [("expected", expected), ("actual", drawing)] {
            if let png = drawing.png { Attachment.record(png, named: "\(name).png", sourceLocation: sourceLocation) }
        }
    }

    private static let tabsPage = """
    <TabView>
        <Tab title="One" systemImage="house" value="a">
            <NavigationStack><List style='navigationTitle("One")'><Text>First</Text></List></NavigationStack>
        </Tab>
        <Tab title="Two" systemImage="gear" value="b">
            <NavigationStack><List style='navigationTitle("Two")'><Text>Second</Text></List></NavigationStack>
        </Tab>
    </TabView>
    """
}

/// How many views SwiftUI has made of ``view``.
@MainActor
private final class Count {
    fileprivate(set) var value = 0

    var view: some View { Counted(count: self) }

    private struct Counted: View {
        let count: Count
        @State private var isNew = true

        var body: some View {
            Color.clear.onAppear {
                if isNew { count.value += 1 }
                isNew = false
            }
        }
    }
}

@Observable
private final class Push {
    var isPushed = false
}

/// With a constant for its columns, a Mac hides the sidebar.
private struct StockColumns: View {
    @State var column: NavigationSplitViewColumn
    @State private var visibility = NavigationSplitViewVisibility.automatic

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: $column) {
            Text("Boxes")
        } content: {
            Text("Letters")
        } detail: {
            Text("Letter")
        }
    }
}

private struct PushView<Content: View>: View {
    @Bindable var push: Push
    let content: (Binding<Bool>) -> Content

    var body: some View { content($push.isPushed) }
}

enum PlaceInApp: CaseIterable { case stack, pushedInStack, column, stackInColumn, pushedInColumn }

/// An app that shows `screen` in one of these places.
private struct AppScreens<Screen: View>: View {
    let place: PlaceInApp
    @ViewBuilder let screen: Screen

    var body: some View {
        switch place {
        case .stack: NavigationStack { screen }
        case .pushedInStack: pushed
        case .column: column { screen }
        case .stackInColumn: column { NavigationStack { screen } }
        case .pushedInColumn: column { pushed }
        }
    }

    private var pushed: some View {
        NavigationStack(path: .constant([1])) { Text("App").navigationDestination(for: Int.self) { _ in screen } }
    }

    @ViewBuilder
    private func column(@ViewBuilder detail: () -> some View) -> some View {
        #if os(tvOS)
        // SwiftUI closes an open sidebar there after some seconds, and the second window is drawn later than that.
        NavigationSplitView(columnVisibility: .constant(.detailOnly), preferredCompactColumn: .constant(.detail)) {
            Text("App")
        } detail: {
            detail()
        }
        #else
        NavigationSplitView(preferredCompactColumn: .constant(.detail)) { Text("App") } detail: { detail() }
        #endif
    }
}
#endif
