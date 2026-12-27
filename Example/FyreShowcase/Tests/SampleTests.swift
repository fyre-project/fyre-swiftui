import Charts
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCharts
import FyreCraneMock
import FyreMapKit
import FyreSwiftUI

/// The Swift code of the articles in `FyreSwiftUI.docc`. These tests are outside of the package, so they only see what an app sees.
/// `DocumentationTests` compares both. A line that an article leaves out stands outside of the part that it shows.
@MainActor
@Suite("The code in the documentation", .oneAtATime)
struct SampleTests {
    private let page = URL(string: "https://app.example/")!

    @Test("Pages, a stylesheet and screens of the app")
    func firstPage() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Hello</Text>")
        host.registerDynamicRoute("/greeting") { request in
            let isWatch = request.accept.profile.target == .watchos
            return .vml("<Text>\(isWatch ? "Hello, watch" : "Hello, everybody else")</Text>")
        }
        host.registerStylesheet("/styles/app.vss", vss: """
        .title { font(.title).bold(); }

        @media (prefers-color-scheme: dark) {
            .title { foregroundStyle(.yellow); }
        }
        """)

        let logo = Data()
        host.registerDynamicRoute("/logo.png") { _ in FyreRouteResponse(contentType: "image/png", body: logo) }
        host.registerNetwork()

        let engine = FyreEngine(host: host, bundledTemplates: """
        <ProgressView template="connecting" />
        <Text template="disconnected">There is no connection.</Text>
        <Text template="error">This page does not open.</Text>
        """)

        FyreDiagnostics.onEvent = { event in print(event.compactDescription) }

        let session = try await engine.openTab(url: page)
        #expect(await waitUntil { session.store.root?.textContent == "Hello" })
        session.navigate(to: page.appending(path: "greeting"))
        #expect(await waitUntil { session.store.root?.textContent.hasPrefix("Hello, ") == true })
        await engine.shutdown()
    }

    @Test("A page that the app opens itself, and the way back")
    func pageOfTheApp() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Orders</Text>")
        host.registerRoute("/orders/42", vml: "<Text>Order 42</Text>")
        let engine = FyreEngine(host: host), order = page.appending(path: "orders/42")
        let session = try await engine.openTab(url: page)
        #expect(await waitUntil { session.store.root?.textContent == "Orders" })
        #expect(!session.canGoBack)
        session.navigate(to: order, presentationHint: .push)
        #expect(await waitUntil { session.store.root?.textContent == "Order 42" })
        #expect(session.canGoBack)
        session.goBack()
        #expect(await waitUntil { session.store.root?.textContent == "Orders" })
        await engine.shutdown()
    }

    /// `PageThatLoads` shows it.
    @Test("The app knows when a page needs a moment")
    func slowPage() async throws {
        let host = LocalVMLMockHost()
        let request = Mutex<UInt64?>(nil)
        host.registerRoute("/", vml: "<Text>Orders</Text>")
        host.registerDynamicRoute("/orders/42") { order in
            request.withLock { $0 = order.id }
            return .later
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: page)
        #expect(await waitUntil { session.store.root?.textContent == "Orders" && !session.isLoading })
        session.navigate(to: page.appending(path: "orders/42"))
        #expect(await waitUntil { session.isLoading && request.withLock(\.self) != nil })
        let number = request.withLock(\.self)
        host.sendAnswer(.vml("<Text>Order 42</Text>"), to: try #require(number))
        #expect(await waitUntil { session.store.root?.textContent == "Order 42" && !session.isLoading })
        await engine.shutdown()
    }

    #if !os(watchOS)
    @Test("A modifier with a button that sends an event")
    func modifierWithAnEvent() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier("closable") { arguments in
            Closable(event: try arguments.value("perform"), label: try arguments.valueIfPresent("label"))
        }
        try await expectMatch("<Text style='padding(40).closable(perform: noteClosed)'>A note</Text>", registry: registry) {
            Text("A note").padding(40).overlay(alignment: .topTrailing) { Button("Close", systemImage: "xmark") {} }
        }
    }
    #endif

    #if !os(watchOS)
    @Test("A chart of the app, whose marks are no views")
    func contentThatIsNoView() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("SalesChart") { node in SalesChart(node: node) }
        registry.registerContent("SalesDay") { node, _ in
            AnyChartContent(BarMark(
                x: .value("Day", node.attributeValue(for: "name") ?? ""),
                y: .value("Orders", node.finiteDouble(for: "orders") ?? 0)
            ))
        }
        registry.registerContentModifier("cornerRadius") { arguments in
            let radius: CGFloat = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.cornerRadius(radius)) }
        }
        try await expectMatch("""
        <SalesChart>
            <SalesDay name="Monday" orders="12" style="cornerRadius(6)" />
            <SalesDay name="Tuesday" orders="9" />
        </SalesChart>
        """, registry: registry) {
            Chart {
                BarMark(x: .value("Day", "Monday"), y: .value("Orders", 12.0)).cornerRadius(6)
                BarMark(x: .value("Day", "Tuesday"), y: .value("Orders", 9.0))
            }
        }
    }
    #endif

    #if !os(watchOS)
    @Test("A chart, by the library for charts")
    func charts() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerCharts()
        try await expectMatch("""
        <Chart style="chartYAxisLabel('Orders'); frame(height: 200)">
            <BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)' style="foregroundStyle(.blue)" />
            <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 19)' style="cornerRadius(4)" />
            <RuleMark y='.value("Goal", 15)' />
        </Chart>
        """, registry: registry) {
            Chart {
                BarMark(x: .value("Day", "Monday"), y: .value("Orders", 12)).foregroundStyle(.blue)
                BarMark(x: .value("Day", "Tuesday"), y: .value("Orders", 19)).cornerRadius(4)
                RuleMark(y: .value("Goal", 15))
            }
            .chartYAxisLabel("Orders").frame(height: 200)
        }
    }
    #endif

    #if !os(watchOS)
    @Test("A map, by the library for maps")
    func maps() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerMaps()
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <Map style="frame(height: 300); mapStyle(.standard(elevation: .realistic))">
            <Marker title="Your order" systemImage="shippingbox" latitude="52.52" longitude="13.40" style="tint(.green)" />
            <MapPolyline coordinates="[[52.52, 13.40], [52.51, 13.42]]" style="stroke(.blue, lineWidth: 4)" />
        </Map>
        """)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: page)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        window.close()
        await engine.shutdown()
    }
    #endif

    @Test("Functions and capabilities of the app, and a test that plays the page")
    func calls() async throws {
        let drafts = Drafts()
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Drafts</Text>")
        let engine = FyreEngine(host: host)
        engine.registry.unregisterCapability(id: FyreCapabilityID.clipboard)
        engine.registry.registerCapability(Scanner())
        engine.registry.registerFunction("deleteDraft") { call in
            guard call.hasUserActivation else { throw FyreCallError(.notAllowed, "Tap Delete first.") }
            return try drafts.delete(call.argument(as: Int.self))
        }

        let session = try await engine.openTab(url: page)
        let answers = Received<FyreCallResponse>()
        host.onCallResponse { _, _, response in answers.add(response) }
        host.emitCall(FyreCall(
            id: 1, tabID: session.id, origin: "https://app.example", url: page,
            hasUserActivation: true, target: "deleteDraft", argumentJSON: "5"
        ))
        #expect(await waitUntil { answers.all.count == 1 })
        #expect(answers.all.first == .value(json: "2"))
        host.emitCall(FyreCall(
            id: 2, tabID: session.id, origin: "https://app.example", url: page,
            target: "com.example.scanner", method: "scan"
        ))
        #expect(await waitUntil { answers.all.count == 2 })
        #expect(answers.all.last == .value(json: "\"4006381333931\""))
        await engine.shutdown()
    }

    @Test("A form that the app answers, more sites, and a file")
    func forms() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: profilePage(problem: ""))
        host.registerDynamicRoute("/profile") { request in
            let email = request.formData.first { $0.name == "email" }?.value ?? ""
            guard email.hasSuffix("@example.com") else {
                return .vml(profilePage(problem: "Use your work address."), status: 422)
            }
            return .redirect(to: "/welcome")
        }
        host.registerRoute("/welcome", vml: "<Text>Welcome</Text>")
        let library = Received<URL>()

        let engine = FyreEngine(host: host)
        engine.additionalSites = ["https://shop.example"]
        engine.onFile = { file in
            guard file.mimeType == "application/pdf" else { return .show }
            return .take { address in library.add(address) }
        }

        let session = try await engine.openTab(url: page)
        #expect(await waitUntil { element("TextField", in: session) != nil })
        let (field, button) = (try #require(element("TextField", in: session)), try #require(element("Button", in: session)))
        session.editControl(field.id, state: .text(value: "ada@example.com", selectionStart: 15, selectionEnd: 15), isFinal: true)
        session.activate(button.id)
        #expect(await waitUntil { session.url?.path() == "/welcome" })
        await close(session, in: engine)
        #expect(library.all.isEmpty)
        await engine.shutdown()
    }

    private nonisolated func profilePage(problem: String) -> String {
        """
        <WebForm action="/profile" method="post">
            <TextField name="email" type="email" required="true">Email</TextField>
            <Text>\(problem)</Text>
            <Button type="submit">Save</Button>
        </WebForm>
        """
    }

    private func close(_ session: FyreTabSession, in engine: FyreEngine) async {
        guard await engine.closeTab(session, promptUnload: true) else { return }
        #expect(engine.session(for: session.id) == nil)
    }

    private func element(_ name: String, in session: FyreTabSession) -> FyreNode? {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.tagName == name { return node }
            nodes += node.children
        }
        return nil
    }
}

/// What came in, in its order, from any thread.
private final class Received<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])
    var all: [Value] { values.withLock(\.self) }

    func add(_ value: Value) { values.withLock { $0.append(value) } }
}

@MainActor
private final class Drafts {
    private var ids = [4, 5, 6]

    /// Returns how many are left.
    func delete(_ id: Int) -> Int {
        ids.removeAll { $0 == id }
        return ids.count
    }
}

private struct PageThatLoads: View {
    let session: FyreTabSession

    var body: some View {
        FyreView(session: session)
            .overlay(alignment: .top) {
                if session.isLoading { ProgressView().progressViewStyle(.linear) }
            }
    }
}

struct Closable: ViewModifier {
    let event: FyreEventName
    let label: String?
    @Environment(FyreNode.self) private var node
    @Environment(\.fyreContext) private var page

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button(label ?? "Close", systemImage: "xmark") {
                page.dispatchCustomEvent(node.id, name: event.rawValue, isFromUser: true)
            }
        }
    }
}

struct SalesChart: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    var body: some View {
        Chart {
            ForEach(page.content(of: node, as: AnyChartContent.self)) { $0.content }
        }
    }
}

struct Scanner: FyreCustomCapability {
    let capabilityID = "com.example.scanner"

    func respond(to call: FyrePageCall) async throws -> (any Encodable)? {
        guard call.method == "scan" else { throw FyreCallError(.notFound, "A scanner can only scan.") }
        return "4006381333931"
    }
}

#if os(macOS) || os(iOS) || os(visionOS)
/// Opens deep links, brings a page back after a restart, and shows the windows that pages open.
private struct WindowsApp: App {
    @State private var engine = FyreEngine(host: LocalVMLMockHost())
    @State private var session: FyreTabSession?

    var body: some Scene {
        WindowGroup {
            if let session {
                FyreView(session: session, deepLinkConfiguration: FyreDeepLinkConfiguration(
                    customSchemeToOrigin: ["planets": URL(string: "https://app.example")!]
                ))
                .fyreStateRestoration(session: session)
                .fyreWindowOpenSupport(session: session, windowID: "page")
            }
        }
        WindowGroup(id: "page", for: FyreWindowOpenRequest.self) { $request in
            if let request { FyreView(window: request, engine: engine) }
        }
    }
}
#endif

#if os(macOS)
// The part of the README for a Mac. It has no `@main` here, and no pages.

private let home = URL(string: "https://app.example/")!

struct QuickStartApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            PageWindow(engine: delegate.engine)
        }
        .commands { PageCommands() }
    }

    // `makeServer()` of above, without `private`.
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = FyreEngine(host: QuickStartApp.makeServer())

    /// The pages that can ask have been asked when the last window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        Task {
            await engine.shutdown()
            app.terminate(nil)
        }
        return false
    }
}

struct PageWindow: View {
    let engine: FyreEngine
    @State private var session: FyreTabSession?

    var body: some View {
        if let session {
            FyreView(session: session)
                .focusedSceneValue(session)
        } else {
            ProgressView()
                .task { session = try? await engine.openTab(url: home) }
        }
    }
}

struct PageCommands: Commands {
    @FocusedValue(FyreTabSession.self) private var session

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Reload") { session?.reload() }.keyboardShortcut("r")
        }
        CommandMenu("History") {
            Button("Back") { session?.goBack() }.keyboardShortcut("[")
            Button("Forward") { session?.goForward() }.keyboardShortcut("]")
            Button("Home") { session?.navigate(to: home) }.keyboardShortcut("h", modifiers: [.command, .shift])
        }
    }
}

extension QuickStartApp {
    static func makeServer() -> LocalVMLMockHost { LocalVMLMockHost() }
}
#endif
