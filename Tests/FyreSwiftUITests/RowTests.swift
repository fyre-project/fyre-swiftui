#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI
import FyreTestSupport

/// What the rows of a `<List>` can do, although the list only builds the ones near the screen.
@Suite("Rows", .oneAtATime)
@MainActor
struct RowTests {
    @Test("A <Group> is as many rows as it has children")
    func numberOfRows() async throws {
        let page = try await ListPage("""
        <List>
            <Text>1</Text>
            <Group><Text>2</Text><!-- Not a row --><Text>3</Text></Group>
            <Group></Group>
            <HStack><Text>4</Text><Text>4</Text></HStack>
            <Group><Group><Text>5</Text></Group></Group>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5)
        await page.engine.shutdown()
    }

    @Test("A <Table> shows all its columns")
    func numberOfColumns() async throws {
        let columns = (1...24).map { "<TableColumn title=\"\($0)\" />" }.joined()
            + "<TableColumn title=\"25\" width=\"90\" />"
        let page = try await ListPage("<Table>\(columns)<TableRow><Text>1</Text></TableRow></Table>")
        defer { page.closeWindow() }
        await page.expectRows(1)
        #expect(page.tableView?.tableColumns.map(\.title) == (1...25).map(String.init))
        #expect(page.tableView?.tableColumns.last?.width == 90)
        await page.engine.shutdown()
    }

    @Test("Swipe actions of a row replace the ones of the list")
    func swipeActions() async throws {
        let page = try await ListPage("""
        <List style="onDelete(perform: remove)">
            <Text>Can go</Text>
            <Text style="swipeActions(content: :actions)">Has actions<Button template="actions">Reply</Button></Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(2)
        let actions = page.rowActions.map { $0.map(\.title) }
        #expect(actions == [["Delete"], ["Reply"]])
        await page.engine.shutdown()
    }

    @Test("Deleting a row says which child of the list it is")
    func deleting() async throws {
        let page = try await ListPage("""
        <List id="list" style="onDelete(perform: remove)">
            <Text>0</Text>
            <Group><Text>1</Text><Text>1</Text></Group>
            <Text>2</Text>
            <Text>3</Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5)
        for row in [4, 2, 1, 0] {
            try page.delete(row: row)
        }
        let details = [3, 1, 1, 0].map { #"{"indices":[\#($0)]}"# }
        let haveArrived = await waitUntil { page.eventDetails == details }
        #expect(haveArrived, "\(page.eventDetails)")
        await page.engine.shutdown()
    }

    @Test("A row keeps its state when the rows around it change")
    func state() async throws {
        let page = try await ListPage("""
        <List id="list">
            <Text>First</Text>
            <Stateful id="row" />
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(2)

        let list = try page.node("list")
        let text = FyreSubtreeNode(id: 900_002, kind: .text, textValue: "New")
        let group = FyreSubtreeNode(id: 900_001, kind: .element, tagName: "Group", children: [text])
        page.host.emitOps(tabID: page.session.id, ops: [
            .insertSubtree(parentID: list.id, previousSiblingID: nil, node: group),
        ])
        await page.expectRows(3)
        try page.change("row", "style", to: "zIndex(1)")
        try page.change("row", "label", to: "Changed")
        let hasChanged = await waitUntil { page.states.labels.contains("Changed") }
        #expect(hasChanged)
        #expect(page.states.identities.count == 1)
        await page.engine.shutdown()
    }

    @Test("A row is selected by its tag, its value or its id")
    func selection() async throws {
        let page = try await ListPage("""
        <List id="list" selectionMode="single">
            <Text id="a">A</Text>
            <Group><Text id="b" tag="tag-b">B</Text></Group>
            <Text id="c" value="value-c">C</Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(3)
        let table = try #require(page.tableView)
        for (row, value) in ["a", "tag-b", "value-c"].enumerated() {
            table.selectRowIndexes([row], byExtendingSelection: false)
            let isSelected = await waitUntil {
                (try? page.node("list"))?.controlState == .selection(values: [value])
            }
            #expect(isSelected, "row \(row)")
        }
        await page.engine.shutdown()
    }
}

/// What every `<Stateful>` row has shown.
@MainActor
private final class States {
    var identities: Set<UUID> = []
    var labels: Set<String> = []
}

private struct Stateful: View {
    let node: FyreNode
    let states: States

    @State private var identity = UUID()

    var body: some View {
        let label = node.attributeValue(for: "label") ?? ""
        states.identities.insert(identity)
        states.labels.insert(label)
        return SwiftUI.Text(label)
    }
}

/// A page in a real window.
@MainActor
private final class ListPage {
    let engine: FyreEngine
    let host = ProgrammaticMockHost()
    let session: FyreTabSession
    let states = States()
    private let window: HostedWindow<FyreView>

    init(_ vml: String) async throws {
        let registry = FyreElementRegistry.standard()
        let states = states
        registry.registerView("Stateful") { Stateful(node: $0, states: states) }
        engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab()
        self.session = session
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, startingNodeID: &nextID)),
        ])
        let hasLoaded = await waitUntil { session.store.root != nil }
        try #require(hasLoaded)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 480))
    }

    func expectRows(_ count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        _ = await waitUntil {
            window.layout()
            return tableView?.numberOfRows == count
        }
        #expect(tableView?.numberOfRows == count, sourceLocation: sourceLocation)
    }

    /// What people see when they swipe a row to the left.
    var rowActions: [[NSTableViewRowAction]] {
        guard let tableView else { return [] }
        return (0..<tableView.numberOfRows).map {
            tableView.delegate?.tableView?(tableView, rowActionsForRow: $0, edge: .trailing) ?? []
        }
    }

    func delete(row: Int) throws {
        typealias Handler = @convention(block) (NSTableViewRowAction, Int) -> Void
        let action = try #require(rowActions[row].first { $0.title == "Delete" })
        let handler = try #require(action.value(forKey: "handler"))
        unsafeBitCast(handler as AnyObject, to: Handler.self)(action, row)
    }

    /// The details of the events that the page would get, in order.
    var eventDetails: [String] {
        host.recordedInputs.compactMap {
            guard case .customEvent(_, _, let detail) = $0.event else { return nil }
            return detail
        }
    }

    func change(_ id: String, _ attribute: String, to value: String) throws {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: try node(id).id, name: attribute, value: value)])
    }

    func node(_ id: String) throws -> FyreNode {
        var nodes = [try #require(session.store.root)]
        while let node = nodes.popLast() {
            if node.explicitID == id { return node }
            nodes.append(contentsOf: node.children)
        }
        throw CocoaError(.fileNoSuchFile)
    }

    func closeWindow() {
        window.close()
    }

    var tableView: NSTableView? {
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let table = view as? NSTableView { return table }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }
}
#endif
