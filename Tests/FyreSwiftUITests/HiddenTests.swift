#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What an element with the `hidden` attribute does besides how it looks, which `FyreRenderingTests` compares.
@MainActor
@Suite("Hidden elements", .oneAtATime)
struct HiddenTests {
    @Test("A hidden element is neither measured nor read out, and stays in the document")
    func outOfSight() async throws {
        let page = try await Page("""
        <VStack>
            <Text id="text">Text</Text>
            <HStack id="part"><Text id="inside" style="padding(4)">Inside</Text></HStack>
        </VStack>
        """)
        #expect(await waitUntil { page.isRendered("text") && page.isRendered("part") && page.isRendered("inside") })
        #expect(await waitUntil { page.labels.contains("Inside") })

        page.set("hidden", of: "part", to: "")
        #expect(await waitUntil { !page.isRendered("part") && !page.isRendered("inside") })
        #expect(page.isRendered("text"))
        #expect(!page.labels.contains("Inside"))
        #expect(page.node("part").attributes == ["id": "part", "hidden": ""])
        #expect(page.node("inside").textContent == "Inside")

        page.set("hidden", of: "part", to: "false")
        #expect(await waitUntil { page.isRendered("part") && page.isRendered("inside") })
        #expect(page.labels.contains("Inside"))
        await page.close()
    }

    @Test("A hidden page is empty")
    func body() async throws {
        let page = try await Page("<vml><body id=\"body\"><Text id=\"text\">Text</Text></body></vml>")
        #expect(await waitUntil { page.isRendered("text") })
        page.set("hidden", of: "body", to: "")
        #expect(await waitUntil { !page.isRendered("text") })
        await page.close()
    }

    @Test("An element that comes back starts anew")
    func startsAnew() async throws {
        var starts = 0
        let page = try await Page("<VStack><Starting id=\"part\"/><Text id=\"text\">Text</Text></VStack>") { registry in
            registry.registerView("Starting") { _ in Starting { starts += 1 } }
        }
        #expect(await waitUntil { starts == 1 && page.isRendered("part") })
        page.set("hidden", of: "part", to: "")
        #expect(await waitUntil { !page.isRendered("part") })
        page.set("hidden", of: "part", to: "false")
        #expect(await waitUntil { starts == 2 })
        await page.close()
    }

    @Test("Hiding inside an animation takes as long as the animation")
    func animates() async throws {
        let page = try await Page("""
        <ZStack id="stack" phase="1" style="animation(.linear(duration: 1000), value: phase)">
            <Rectangle id="part" style="fill(.red).transition(.opacity)" />
            <Text id="text" style="transition(.identity)">Text</Text>
        </ZStack>
        """)
        #expect(await waitUntil { page.isRendered("part") && page.isRendered("text") })
        // The other text goes at once, which says when the page is up to date.
        page.set([("hidden", "part", ""), ("phase", "stack", "2"), ("hidden", "text", "")])
        #expect(await waitUntil { !page.isRendered("text") })
        #expect(page.isRendered("part"))
        await page.close()
    }

    @Test("An event of a list counts its hidden rows")
    func rowEvents() async throws {
        let page = try await Page("""
        <List style="onDelete(perform: remove)">
            <Text>0</Text>
            <Text id="1">1</Text>
            <Text>2</Text>
            <Text id="3" hidden="">3</Text>
            <Text>4</Text>
        </List>
        """)
        #expect(await page.rows(become: 4))
        page.set("hidden", of: "1", to: "")
        #expect(await page.rows(become: 3))
        try page.delete(row: 1)
        try page.delete(row: 2)
        #expect(await waitUntil { page.eventDetails.count == 2 })
        #expect(page.eventDetails == [#"{"indices":[2]}"#, #"{"indices":[4]}"#])
        page.set("hidden", of: "3", to: "false")
        #expect(await page.rows(become: 4))
        await page.close()
    }

    @Test("An event of a list counts its empty views, which are no rows")
    func rowEventsAfterAnEmptyView() async throws {
        let page = try await Page("""
        <List style="onDelete(perform: remove)">
            <Text>0</Text>
            <EmptyView />
            <Text>2</Text>
        </List>
        """)
        #expect(await page.rows(become: 2))
        try page.delete(row: 1)
        #expect(await waitUntil { page.eventDetails.count == 1 })
        #expect(page.eventDetails == [#"{"indices":[2]}"#])
        await page.close()
    }

    @Test("A hidden item is not in the toolbar")
    func toolbar() async throws {
        let page = try await Page("""
        <NavigationStack>
            <Text style="toolbar(content: actions)">Body
                <ToolbarItem template="actions" id="one"><Button>One</Button></ToolbarItem>
                <ToolbarItem template="actions"><Button>Two</Button></ToolbarItem>
                <ToolbarItemGroup template="actions" hidden=""><Button>Three</Button></ToolbarItemGroup>
            </Text>
        </NavigationStack>
        """)
        #expect(await waitUntil { page.toolbarLabels == ["One", "Two"] }, "\(page.toolbarLabels)")
        page.set("hidden", of: "one", to: "")
        #expect(await waitUntil { page.toolbarLabels == ["Two"] }, "\(page.toolbarLabels)")
        await page.close()
    }

    @Test("A page can switch between two navigation stacks")
    func navigationStacks() async throws {
        let page = try await Page("""
        <VStack>
            <VStack id="first"><NavigationStack><Text id="one">One</Text></NavigationStack></VStack>
            <VStack id="second" hidden=""><NavigationStack><Text id="two">Two</Text></NavigationStack></VStack>
        </VStack>
        """)
        #expect(await waitUntil { page.isRendered("one") })
        #expect(!page.isRendered("two"))
        page.set([("hidden", "first", ""), ("hidden", "second", "false")])
        #expect(await waitUntil { page.isRendered("two") && !page.isRendered("one") })
        await page.close()
    }

    @Test("A template that is hidden is not reported as missing")
    func hiddenTemplate() async throws {
        let diagnostics = try await captureDiagnostics {
            var nextID: FyreNodeID = 1
            let root = FyreNode(subtree: try LocalVMLParser.parse("""
            <Text style="overlay(content: :badge)">Text<Text template="badge" hidden="">1</Text></Text>
            """, startingNodeID: &nextID))
            let engine = FyreEngine(host: ProgrammaticMockHost())
            let session = FyreTabSession(id: 1, engine: engine)
            HostedWindow(
                NodeView(node: root).fyreSessionEnvironment(session), size: CGSize(width: 100, height: 100)
            ).close()
        }
        #expect(diagnostics.map(\.code) == [])
    }
}

/// Says when SwiftUI makes a new view for it.
private struct Starting: View {
    let start: () -> Void
    @State private var hasStarted = false

    var body: some View {
        SwiftUI.Text("Part").onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            start()
        }
    }
}

/// A page in a window. The test plays the engine.
@MainActor
private final class Page {
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let engine: FyreEngine
    private let host = ProgrammaticMockHost()

    init(_ vml: String, register: (FyreElementRegistry) -> Void = { _ in }) async throws {
        let registry = FyreElementRegistry.standard()
        register(registry)
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)),
        ])
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        let hasAppeared = await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared }
        #expect(hasAppeared)
    }

    func node(_ id: String) -> FyreNode {
        var nodes = [session.store.root!]
        while let node = nodes.popLast() {
            if node.explicitID == id { return node }
            nodes += node.children
        }
        fatalError("There is no element \(id)")
    }

    func isRendered(_ id: String) -> Bool {
        window.layout()
        return session.geometry.isRendered(node(id).id)
    }

    func set(_ name: String, of id: String, to value: String) {
        set([(name, id, value)])
    }

    func set(_ changes: [(name: String, id: String, value: String)]) {
        host.emitOps(tabID: session.id, ops: changes.map {
            .setAttribute(nodeID: node($0.id).id, name: $0.name, value: $0.value)
        })
    }

    /// What VoiceOver reads.
    var labels: [String] {
        window.accessibilityElements.flatMap(\.all).flatMap { [$0.label, $0.value].compactMap(\.self) }
    }

    var toolbarLabels: [String] {
        window.toolbarAccessibilityElements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") }.compactMap(\.label)
    }

    private var tableView: NSTableView? {
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let table = view as? NSTableView { return table }
            views += view.subviews
        }
        return nil
    }

    func rows(become count: Int) async -> Bool {
        await waitUntil {
            self.window.layout()
            return self.tableView?.numberOfRows == count
        }
    }

    func delete(row: Int) throws {
        typealias Handler = @convention(block) (NSTableViewRowAction, Int) -> Void
        let table = try #require(tableView)
        let actions = table.delegate?.tableView?(table, rowActionsForRow: row, edge: .trailing) ?? []
        let action = try #require(actions.first { $0.title == "Delete" })
        let handler = try #require(action.value(forKey: "handler"))
        unsafeBitCast(handler as AnyObject, to: Handler.self)(action, row)
    }

    /// The details of the events that the page would get, in order.
    var eventDetails: [String] {
        host.recordedInputs.compactMap {
            guard case .customEvent(_, _, let detail, _) = $0.event else { return nil }
            return detail
        }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
