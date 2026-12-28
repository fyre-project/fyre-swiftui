import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// How long the spinner stays after the user has pulled an element down (client-spec 4.2).
@MainActor
@Suite("Pull to refresh", .oneAtATime)
struct RefreshTests {
    /// Something new in the list with the mails.
    enum Change: CaseIterable {
        case text, attribute, newRow, style, lostRow

        @MainActor
        fileprivate func op(on page: Page) throws -> RenderOp {
            let (mails, mail) = (try page.node("mails"), try page.node("mail"))
            return switch self {
            case .text: .setText(nodeID: try #require(mail.children.first?.id), text: "New")
            case .attribute: .setAttribute(nodeID: mails.id, name: "title", value: "New")
            case .newRow: .insertSubtree(
                parentID: mails.id, previousSiblingID: mail.id, node: FyreSubtreeNode(id: 1000, kind: .element, tagName: "Divider")
            )
            case .style: .setResolvedStyles(nodeID: mail.id, statements: ["bold()"])
            case .lostRow: .removeNode(nodeID: mail.id)
            }
        }
    }

    @Test("While a script waits for the new data, the spinner stays, whatever changes and however long it takes")
    func waitingScript() async throws {
        let page = try await Page()
        await page.pull("mails")
        page.host.emitOps(tabID: page.session.id, ops: [.setAttribute(nodeID: try page.node("clock").id, name: "title", value: "12:01")])
        await page.expectSpinners(["mails"])
        for change in Change.allCases { page.host.emitOps(tabID: page.session.id, ops: [try change.op(on: page)]) }
        await page.expectSpinners(["mails"])
        page.passTime()
        await page.expectSpinners(["mails"])
        try page.end("mails", hasWaited: true)
        await page.expectSpinners([])
        await page.close()
    }

    /// SwiftUI cancels its task when the content of a `ScrollView` changes. In an app, the function that loads something can go on.
    @Test("The spinner stays when SwiftUI cancels its task, because the script does not hear of that")
    func cancelledTask() async throws {
        let page = try await Page()
        await page.pull("mails")
        page.cancelTasks()
        await page.expectSpinners(["mails"])
        try page.end("mails", hasWaited: true)
        await page.expectSpinners([])
        await page.close()
    }

    @Test("If no script waits, the spinner goes with the next change in the element", arguments: Change.allCases)
    func nextChange(change: Change) async throws {
        let page = try await Page()
        await page.pull("mails")
        try page.end("mails", hasWaited: false)
        page.host.emitOps(tabID: page.session.id, ops: [
            .setAttribute(nodeID: try page.node("clock").id, name: "title", value: "12:01"),
            .setAttribute(nodeID: try page.node("headline").id, name: "title", value: "New"),
            .scrollIntoView(nodeID: try page.node("mail").id),
        ])
        await page.expectSpinners(["mails"])
        page.host.emitOps(tabID: page.session.id, ops: [try change.op(on: page)])
        await page.expectSpinners([])
        await page.close()
    }

    @Test("If the element has changed before the page is done, the spinner goes then", arguments: Change.allCases)
    func earlierChange(change: Change) async throws {
        let page = try await Page()
        await page.pull("mails")
        page.host.emitOps(tabID: page.session.id, ops: [try change.op(on: page)])
        await page.expectSpinners(["mails"])
        try page.end("mails", hasWaited: false)
        await page.expectSpinners([])
        await page.close()
    }

    /// Only `refresh` has `waitUntil`, so the engine says nothing about another event.
    @Test("If nothing changes, the spinner goes 1.5 seconds after the pull", arguments: ["", "action: reload"])
    func nothingChanges(argument: String) async throws {
        let page = try await Page(argument: argument)
        await page.pull("mails")
        if argument.isEmpty { try page.end("mails", hasWaited: false) }
        await page.expectSpinners(["mails"])
        #expect(page.sleeps == [.milliseconds(1500)])
        page.passTime()
        await page.expectSpinners([])
        await page.close()
    }

    @Test("Each element has a spinner of its own")
    func twoElements() async throws {
        let page = try await Page()
        await page.pull("mails")
        await page.pull("news")
        await page.expectSpinners(["mails", "news"])
        try page.end("mails", hasWaited: true)
        await page.expectSpinners(["news"])
        try page.end("news", hasWaited: true)
        await page.expectSpinners([])
        await page.close()
    }

    /// Nobody answers any more.
    @Test("No spinner stays when the tab closes, and none comes afterwards")
    func closedTab() async throws {
        let page = try await Page()
        await page.pull("mails")
        await page.engine.closeTab(page.session)
        #expect(await waitUntil { page.spinning == [] })
        page.start("mails")
        #expect(await waitUntil { page.spinning == [] })
        await page.close()
    }

    @Test("A page that still waits does not keep a tab that its app lets go of")
    func forgottenTab() async throws {
        var page: Page? = try await Page()
        await page?.pull("mails")
        weak let session = page?.session
        #expect(session != nil)
        page?.passTime()
        page = nil
        #expect(await waitUntil { session == nil })
    }

    #if os(iOS) || os(visionOS)
    @Test("The spinner of the system stays as long as in SwiftUI", arguments: ["List", "ScrollView"])
    func spinnerOfSystem(name: String) async throws {
        let size = CGSize(width: 320, height: 400)
        let (work, end) = AsyncStream<Never>.makeStream()
        // A page is always in a stack.
        let stock = HostedWindow(SwiftUI.NavigationStack { StockView(isList: name == "List", work: work) }, size: size)
        #expect(await waitUntil { stock.hasAppeared })
        stock.pullDown()
        #if os(visionOS)
        // On visionOS 27.3, the spinner of a list in a stack only comes when a hand really pulls the list, also in SwiftUI.
        guard stock.isRefreshing else {
            stock.close()
            try Test.cancel("SwiftUI shows no spinner here, either.")
        }
        #endif
        #expect(stock.isRefreshing)
        end.finish()
        #expect(await waitUntil { !stock.isRefreshing })
        stock.close()

        let page = try await Page(container: name)
        let window = HostedWindow(FyreView(session: page.session), size: size)
        #expect(await waitUntil { window.hasAppeared })
        window.pullDown()
        #expect(await waitUntil { page.requests == 1 })
        for change in Change.allCases { page.host.emitOps(tabID: page.session.id, ops: [try change.op(on: page)]) }
        await page.settle()
        // SwiftUI needs a moment to cancel its task.
        #expect(await staysTrue { window.isRefreshing })
        try page.end("mails", hasWaited: true)
        #expect(await waitUntil { !window.isRefreshing })
        window.close()
        await page.close()
    }

    private struct StockView: View {
        let isList: Bool
        let work: AsyncStream<Never>

        var body: some View {
            if isList {
                SwiftUI.List { SwiftUI.Text("A row") }.refreshable { for await _ in work {} }
            } else {
                SwiftUI.ScrollView { SwiftUI.Text("A row") }.refreshable { for await _ in work {} }
            }
        }
    }
    #endif
}

/// A page with two elements that the user can pull down. The test is the page, the user and the clock.
@MainActor
private final class Page {
    let host = ProgrammaticMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    /// The elements with a spinner.
    private(set) var spinning: Set<String> = []
    /// How long the client has wanted to wait.
    private(set) var sleeps: [Duration] = []
    private var sleepers: [CheckedContinuation<Void, Never>] = []
    private var tasks: [Task<Void, Never>] = []
    private let actions = Actions()

    /// What SwiftUI calls when the user pulls something down.
    @MainActor
    private final class Actions {
        var all: [String: RefreshAction] = [:]
    }

    /// Stands for a view that the user can pull down.
    private struct Puller: View {
        let report: (RefreshAction?) -> Void
        @Environment(\.refresh) private var refresh

        var body: some View {
            let _ = report(refresh)
            SwiftUI.Color.clear
        }
    }

    /// `argument` is that of `refreshable`, and `container` the element with the mails.
    init(container: String = "VStack", argument: String = "") async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Puller") { [actions] node in
            Puller { actions.all[node.attributeValue(for: "for") ?? ""] = $0 }
        }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse("""
        <VStack>
            <\(container) id="mails" style="refreshable(\(argument))"><Puller for="mails"/><Text id="mail">A row</Text></\(container)>
            <VStack id="news" style="refreshable()"><Puller for="news"/><Text id="headline">A row</Text></VStack>
            <Text id="clock">12:00</Text>
        </VStack>
        """, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { self.session.store.root != nil })
        session.sleep = { [weak self] duration in
            await withCheckedContinuation {
                self?.sleeps.append(duration)
                self?.sleepers.append($0)
            }
        }
        // `FyreView` needs a window, and there is none on a watch.
        if let root = session.store.root {
            ImageRenderer(content: NodeView(node: root).fyreSessionEnvironment(session)).render { _, _ in }
        }
        #expect(container != "VStack" || actions.all.keys.sorted() == ["mails", "news"])
    }

    func close() async {
        passTime()
        await engine.shutdown()
    }

    func node(_ id: String) throws -> FyreNode { try #require(session.store.root?.descendant(withID: id)) }

    /// How often the page has heard that the user has pulled something down.
    var requests: Int {
        host.recordedInputs.count { if case .customEvent = $0.event { true } else { false } }
    }

    /// The user pulls an element down, and the page hears of it.
    func pull(_ id: String) async {
        let old = requests
        start(id)
        #expect(await waitUntil { self.requests == old + 1 })
    }

    /// The user pulls an element down.
    func start(_ id: String) {
        guard let action = actions.all[id] else { return }
        spinning.insert(id)
        tasks.append(Task { [weak self] in
            await action()
            self?.spinning.remove(id)
        })
    }

    func cancelTasks() {
        for task in tasks { task.cancel() }
    }

    /// The engine says that the page is done.
    func end(_ id: String, hasWaited: Bool) throws {
        host.emitRefreshEnd(tabID: session.id, nodeID: try node(id).id, hasWaited: hasWaited)
    }

    /// Everything that the client waits for by the clock is over.
    func passTime() {
        for sleeper in sleepers { sleeper.resume() }
        sleepers = []
    }

    /// Waits until the client has done all that the engine has said.
    func settle() async {
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        // A spinner that ends needs a few turns.
        for _ in 1...20 { await Task.yield() }
    }

    func expectSpinners(_ ids: Set<String>, sourceLocation: SourceLocation = #_sourceLocation) async {
        await settle()
        #expect(await waitUntil { self.spinning == ids }, "\(spinning)", sourceLocation: sourceLocation)
    }
}
