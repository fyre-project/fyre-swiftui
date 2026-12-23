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

    @Test("An element of the app is as many rows as it shows views")
    func elementsOfTheApp() async throws {
        let page = try await ListPage("""
        <List id="list">
            <Text>0</Text>
            <Views id="none" count="0" />
            <Views id="two" count="2" />
            <Unknown />
            <Table />
            <Unknown><Text>3</Text><Text>4</Text></Unknown>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5)
        #expect(page.session.geometry.layoutBox(for: try page.node("none").id) == nil)
        let two = try page.node("two").id
        let isMeasured = await waitUntil { page.session.geometry.layoutBox(for: two) != nil }
        #expect(isMeasured)
        let box = try #require(page.session.geometry.layoutBox(for: two))
        let row = try #require(page.tableView).rect(ofRow: 1)
        #expect(box.height > row.height, "It is where both of its rows are")

        try page.change("two", "count", to: "1")
        await page.expectRows(4)
        let hasShrunk = await waitUntil {
            page.session.geometry.layoutBox(for: two).map { $0.height < box.height / 2 + 1 } ?? false
        }
        #expect(hasShrunk)

        try page.change("none", "count", to: "1")
        await page.expectRows(5)
        try page.change("two", "count", to: "0")
        await page.expectRows(4)
        await page.engine.shutdown()
    }

    @Test("A <DisclosureGroup> is a row for its label and one for each child")
    func disclosureGroup() async throws {
        let page = try await ListPage("""
        <List>
            <DisclosureGroup isExpanded="true">
                <Text template="label">Label</Text>
                <Text>1</Text>
                <Text>2</Text>
            </DisclosureGroup>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(3)
        await page.engine.shutdown()
    }

    @Test("A style says what people can do with a row")
    func whatPeopleCanDo() async throws {
        let page = try await ListPage("""
        <List selectionMode="single" id="list" style="onDelete(perform: remove).onMove(perform: move)">
            <Text id="0">0</Text>
            <Text id="1" style="deleteDisabled(true)">1</Text>
            <Text id="2" style="selectionDisabled().padding(1)">2</Text>
            <Text id="3" style="moveDisabled(true)">3</Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(4)
        #expect(page.rowActions.map(\.count) == [1, 0, 1, 1])
        #expect(try page.movableRows == [0, 1, 2])
        try await page.selectEachRow()
        #expect(page.selected == ["0", "1", "3"])
        await page.engine.shutdown()
    }

    @Test("A style can turn off deleting and selecting without a list that moves its rows")
    func whatPeopleCanDoWithLazyRows() async throws {
        let page = try await ListPage("""
        <List selectionMode="single" id="list" style="onDelete(perform: remove)">
            <Text id="0">0</Text>
            <Text id="1" style="deleteDisabled(true)">1</Text>
            <Text id="2" style="selectionDisabled().padding(1)">2</Text>
            <Text id="3" style="tag('three')">3</Text>
            <Text id="4" style="tag(4)">4</Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5)
        #expect(page.rowActions.map(\.count) == [1, 0, 1, 1, 1])
        try await page.selectEachRow()
        #expect(page.selected == ["0", "1", "three", "4"])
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

/// Shows as many views as its `count` says.
private struct Views: View {
    let node: FyreNode

    var body: some View {
        ForEach(0..<(node.attributeValue(for: "count").flatMap(Int.init) ?? 0), id: \.self) { SwiftUI.Text("\($0)") }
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
        registry.registerView("Views") { Views(node: $0) }
        engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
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

    /// The rows that people can drag to another place.
    var movableRows: [Int] {
        get throws {
            let table = try #require(tableView)
            return (0..<table.numberOfRows).filter { row in
                let frame = table.rect(ofRow: row)
                return table.canDragRows(with: [row], at: NSPoint(x: frame.midX, y: frame.midY))
            }
        }
    }

    /// Selects one row after the other.
    func selectEachRow() async throws {
        let table = try #require(tableView)
        for row in 0..<table.numberOfRows {
            table.selectRowIndexes([row], byExtendingSelection: false)
            _ = await waitUntilStill { self.selected.count }
        }
    }

    /// What people have selected, in order.
    var selected: [String] {
        host.recordedInputs.flatMap {
            guard case .editControl(_, .selection(let values), _, _) = $0.event else { return [String]() }
            return values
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
            guard case .customEvent(_, _, let detail, _) = $0.event else { return nil }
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
