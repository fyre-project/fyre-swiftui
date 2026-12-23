#if !os(watchOS)
import FyreBridge
import FyreSwiftUI
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// Pages that start with tabs, with columns or with nothing of the kind, next to the same app in SwiftUI.
@MainActor
@Suite("Navigation containers", .oneAtATime)
struct NavigationContainerTests {
    private let size = CGSize(width: 400, height: 600)

    @Test("A page of tabs has one bar, at the place where SwiftUI has it")
    func tabs() async throws {
        try await expectMatch(Self.tabsPage, size: size) {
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
        """, size: size) {
            TabView(selection: .constant("a")) {
                Tab("One", systemImage: "house", value: "a") { List { Text("First") } }
                Tab("Two", systemImage: "gear", value: "b") { List { Text("Second") } }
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
        """, size: CGSize(width: 900, height: 600)) {
            NavigationSplitView {
                List { Text("Inbox") }.navigationTitle("Boxes")
            } detail: {
                NavigationStack { Text("Hello").navigationTitle("Letter") }
            }
        }
    }

    @Test("A first page without a stack has no bar")
    func plainPage() async throws {
        try await expectMatch("<List><Text>First</Text></List>", size: size) {
            List { Text("First") }
        }
    }

    @Test("A page that covers the tabs has the bar and the back button of SwiftUI")
    func pageAboveTabs() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/tabs", vml: Self.tabsPage)
        host.registerRoute("/letter", vml: #"<List style='navigationTitle("Letter")'><Text>Hello</Text></List>"#)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/tabs"))
        let window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        window.close()

        session.navigate(to: URL(string: "https://fyre.local/letter")!)
        #expect(await waitUntil { session.navigation.path.count == 1 })
        await expectMatch(FyreView(session: session), size: size) {
            NavigationStack(path: .constant([1])) {
                Text("Tabs").navigationDestination(for: Int.self) { _ in
                    List { Text("Hello") }.navigationTitle("Letter")
                }
            }
        }
        await engine.shutdown()
    }

    @Test("The page below looks as before when the user comes back from a page of tabs")
    func backFromTabs() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/login", vml: "<List><Text>Log In</Text></List>")
        host.registerRoute("/tabs", vml: Self.tabsPage)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/login"))
        let window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        let before = try #require(await settledDrawing { window.draw() })

        session.navigate(to: URL(string: "https://fyre.local/tabs")!)
        #expect(await waitUntil { session.navigation.path.count == 1 })
        let tabs = try #require(await settledDrawing { window.draw() })
        #expect(!tabs.looksLike(before))
        // As the back button does it.
        session.navigation.path = []
        #expect(await waitUntil { session.navigation.rootEntry?.id == session.navigation.activeCommittedEntryKey })
        let after = try #require(await settledDrawing(expected: before) {
            #if os(macOS)
            // The bar of the tabs has made the window larger.
            window.window.setContentSize(size)
            #endif
            return window.draw()
        })
        #expect(after.looksLike(before))
        window.close()
        await engine.shutdown()
    }

    @Test("An app can show a FyreView anywhere, and the next page looks as in SwiftUI", arguments: PlaceInApp.allCases)
    func pageInApp(place: PlaceInApp) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/letters", vml: "<NavigationStack><List><Text>Letters</Text></List></NavigationStack>")
        host.registerRoute("/letter", vml: #"<List style='navigationTitle("Letter")'><Text>Hello</Text></List>"#)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/letters"))
        let size = CGSize(width: 500, height: 240)
        let window = HostedWindow(AppScreens(place: place) { FyreView(session: session) }, size: size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        session.navigate(to: URL(string: "https://fyre.local/letter")!)
        #expect(await waitUntil { session.hasMountedDestination })
        window.close()

        await expectMatch(AppScreens(place: place) { FyreView(session: session) }, size: size) {
            AppScreens(place: place == .column ? .stackInColumn : place) {
                List { Text("Letters") }.navigationDestination(isPresented: .constant(true)) {
                    List { Text("Hello") }.navigationTitle("Letter")
                }
            }
        }
        await engine.shutdown()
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

    private func column(@ViewBuilder detail: () -> some View) -> some View {
        NavigationSplitView(preferredCompactColumn: .constant(.detail)) { Text("App") } detail: { detail() }
    }
}
#endif
