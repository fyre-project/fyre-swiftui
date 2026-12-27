#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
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

    @Test("A <Section> in a <Table> shows its header and its rows, as in SwiftUI")
    func sectionsOfATable() async throws {
        let stock = HostedWindow(StockSections(), size: CGSize(width: 320, height: 480))
        defer { stock.close() }
        let page = try await ListPage("""
        <VStack>
            <Stateful id="marker" />
            <Table selectionMode="single">
                <TableColumn title="Name" />
                <TableRow id="Ada"><Text>Ada</Text></TableRow>
                <Section>
                    <Text id="navy" template="header">Navy</Text>
                    <TableRow id="Grace"><Text>Grace</Text></TableRow>
                    <Group><TableRow id="Jean"><Text>Jean</Text></TableRow></Group>
                </Section>
                <Section><TableRow id="Alan"><Text>Alan</Text></TableRow></Section>
                <Section><Text template="header">Empty</Text></Section>
                <Section id="closed" isExpanded="false">
                    <Text template="header">Closed</Text>
                    <TableRow id="Edith"><Text>Edith</Text></TableRow>
                </Section>
            </Table>
        </VStack>
        """)
        defer { page.closeWindow() }
        var rows = 0
        let isShown = await waitUntil {
            stock.layout()
            var views = [stock.window.contentView].compactMap(\.self)
            while let view = views.popLast() {
                if let table = view as? NSTableView { rows = table.numberOfRows }
                views += view.subviews
            }
            return rows >= 4
        }
        #expect(isShown, "SwiftUI shows \(rows) rows")
        await page.expectRows(rows)
        let header = try page.node("navy").id
        let isHeaderShown = await waitUntil { page.session.geometry.layoutBox(for: header) != nil }
        #expect(isHeaderShown)
        try await page.selectEachRow()
        #expect(page.selected == ["Ada", "Grace", "Jean", "Alan"])
        // An engine reads the state from the attribute, and sends both.
        let closed = try page.node("closed").id
        await page.change([
            .setAttribute(nodeID: closed, name: "isExpanded", value: "true"),
            .setControlState(nodeID: closed, state: .checked(true)),
        ])
        await page.expectRows(rows + 1)
        try await page.selectEachRow()
        #expect(page.selected.suffix(5) == ["Ada", "Grace", "Jean", "Alan", "Edith"])
        await page.change([.setAttribute(nodeID: closed, name: "disabled", value: "")])
        try await page.selectEachRow()
        #expect(page.selected.suffix(4) == ["Ada", "Grace", "Jean", "Alan"])
        await page.engine.shutdown()
    }

    @Test("A <Table> reports nothing when rows leave the screen, or when its window closes")
    func rowsThatLeave() async throws {
        let row = "<TableRow><Text>Ada</Text><HStack><Text>London</Text></HStack></TableRow>"
        let page = try await ListPage("""
        <VStack>
            <Stateful id="marker" />
            <Table>
                <TableColumn title="Name" /><TableColumn title="City" />
                \(String(repeating: row, count: 200))
            </Table>
        </VStack>
        """)
        var reports: [String] = []
        FyreDiagnostics.onEvent = { reports.append($0.message) }
        await page.expectRows(200)
        let table = try #require(page.tableView)
        for row in [199, 0, 100, 0] {
            table.scrollRowToVisible(row)
            await page.change([])
        }
        page.closeWindow()
        // A report from the body of a view arrives in a task of its own. This one starts later, so it ends later.
        await Task { @MainActor in }.value
        #expect(reports == [])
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
            <Text id="3" tag="three">3</Text>
            <Text id="4" tag="4">4</Text>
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

    @Test("The Swift code of an element can say what people can do with its row", arguments: [0, 500])
    func swiftCode(rowsBehind: Int) async throws {
        let page = try await ListPage("""
        <List selectionMode="single" id="list" style="onDelete(perform: remove).onMove(perform: move)">
            <Text id="0">0</Text>
            <Styled id="1" deleteDisabled="true" />
            <Styled id="2" selectionDisabled="true" />
            <Styled id="3" moveDisabled="true" tag="three" />
            <Styled id="4" style="deleteDisabled(true)" />
            \(String(repeating: "<Text>More</Text>", count: rowsBehind))
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5 + rowsBehind)
        #expect(page.rowActions.prefix(5).map(\.count) == [1, 0, 1, 1, 1])
        #expect(try page.movableRows.prefix(4) == [0, 1, 2, 4])
        try await page.selectEachRow(5)
        #expect(page.selected == ["0", "1", "three", "4"])

        try page.change("1", "deleteDisabled", to: "false")
        let canDelete = await waitUntil { page.rowActions[1].count == 1 }
        #expect(canDelete)
        await page.engine.shutdown()
    }

    @Test("Swipe actions in the Swift code of an element replace the ones of the list")
    func swipeActionsInSwiftCode() async throws {
        let page = try await ListPage("""
        <List style="onDelete(perform: remove)"><Text>Can go</Text><Swiped /></List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(2)
        #expect(page.rowActions.map { $0.map(\.title) } == [["Delete"], ["Reply"]])
        await page.engine.shutdown()
    }

    /// What never shows anything is no row.
    @Test("Deleting a row says which child of the list it is, also in a long list", arguments: [0, 500])
    func deleting(rowsBehind: Int) async throws {
        let page = try await ListPage("""
        <List id="list" style="onDelete(perform: remove)">
            <style>Text { bold(); }</style>
            <Text>0</Text>
            <Group><Text>1</Text><Text>1</Text></Group>
            <script>1</script>
            <Text>2</Text>
            <Text>3</Text>
            \(String(repeating: "<Text>More</Text>", count: rowsBehind))
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(5 + rowsBehind)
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
        let hasChanged = await waitUntil { page.states.labels["row"] == "Changed" }
        #expect(hasChanged)
        #expect(page.states.takeRecreated() == [])
        await page.engine.shutdown()
    }

    private nonisolated static let containers = [
        "List", #"List selectionMode="single""#, #"List style="onMove(perform: move)""#,
        #"List style="reorderable().reorderContainer(move: move)""#, "Form", "LazyVStack", "LazyVGrid",
    ]

    @Test("Rows stay the same views when a section comes or goes anywhere", arguments: containers)
    func newSection(container: String) async throws {
        let page = try await pageWithSections(in: container)
        defer { page.closeWindow() }
        let parent = try page.node("container")
        let places = [nil] + parent.children.filter { $0.kind == .element }.map(\.id)
        for (index, place) in places.enumerated() {
            let section = section(900_000, holding: ["id": "new-\(index)"])
            await page.change([.insertSubtree(parentID: parent.id, previousSiblingID: place, node: section)])
            #expect(page.states.labels["new-\(index)"] != nil)
            #expect(page.states.takeRecreated() == [], "A section came to place \(index)")
            await page.change([.removeNode(nodeID: section.id)])
            #expect(page.states.takeRecreated() == [], "A section went from place \(index)")
        }
        await page.engine.shutdown()
    }

    @Test("The other rows stay the same views when one moves into a new section", arguments: containers)
    func rowMovesIntoNewSection(container: String) async throws {
        let page = try await pageWithSections(in: container)
        defer { page.closeWindow() }
        let row = try page.node("1")
        await page.change([
            .insertSubtree(
                parentID: try page.node("container").id,
                previousSiblingID: row.id,
                node: section(900_000, holding: ["id": "1", "label": "Moved"])
            ),
            .removeNode(nodeID: row.id),
        ])
        #expect(page.states.labels["1"] == "Moved")
        #expect(page.states.takeRecreated().filter { $0 != "1" } == [])
        await page.engine.shutdown()
    }

    @Test("Rows behind a new section still show what changes", arguments: containers)
    func changeBehindNewSection(container: String) async throws {
        let page = try await pageWithSections(in: container)
        defer { page.closeWindow() }
        let parent = try page.node("container").id
        await page.change([.insertSubtree(
            parentID: parent,
            previousSiblingID: try page.node("0").id,
            node: section(900_000, holding: ["id": "new"])
        )])
        for id in ["1", "4", "7"] {
            // For SwiftUI, an element with the id of the old one is the same row.
            let old = try page.node(id)
            let new = FyreSubtreeNode(
                id: old.id + 800_000, kind: .element, tagName: "Stateful", attributes: ["id": id, "label": "Changed"]
            )
            await page.change([
                .insertSubtree(parentID: parent, previousSiblingID: old.id, node: new),
                .removeNode(nodeID: old.id),
            ])
            #expect(page.states.labels[id] == "Changed")
        }
        #expect(page.states.takeRecreated() == [])
        await page.engine.shutdown()
    }

    @Test("Somebody goes on typing when a section comes in front of the row", arguments: ["List", "Form", "LazyVStack"])
    func typingBehindNewSection(container: String) async throws {
        func texts(_ range: Range<Int>) -> String { range.map { "<Text id=\"\($0)\">\($0)</Text>" }.joined() }
        let list = "<\(container) id=\"container\">\(texts(0..<30))<TextField value=\"ab\" />\(texts(30..<60))</\(container)>"
        let page = try await ListPage("""
        <VStack>
            <Stateful id="marker" />
            \(container == "List" ? list : "<ScrollView>\(list)</ScrollView>")
        </VStack>
        """)
        defer { page.closeWindow() }
        await page.change([.scrollIntoView(nodeID: try page.node("29").id, anchor: .center)])
        let hasField = await waitUntil { page.find(NSTextField.self) != nil }
        try #require(hasField)
        let field = try #require(page.find(NSTextField.self))
        page.makeFirstResponder(field)
        let editor = try #require(field.currentEditor())
        editor.selectedRange = NSRange(location: 1, length: 0)
        let clipView = try #require(field.enclosingScrollView?.contentView)
        let position = try #require(await waitUntilStill { clipView.bounds.minY })
        #expect(position > 0)

        await page.change([.insertSubtree(
            parentID: try page.node("container").id,
            previousSiblingID: try page.node("29").id,
            node: section(900_000, holding: ["id": "new"])
        )])
        #expect(page.states.labels["new"] != nil)
        #expect(page.find(NSTextField.self) === field)
        #expect(field.currentEditor() === editor)
        #expect(editor.selectedRange == NSRange(location: 1, length: 0))
        #expect(abs(clipView.bounds.minY - position) < 1)
        await page.engine.shutdown()
    }

    @Test("A list stays where somebody has scrolled when it becomes long")
    func growing() async throws {
        let rows = (0..<500).map { "<Text id=\"\($0)\">\($0)</Text>" }.joined()
        let page = try await ListPage("<VStack><Stateful id=\"marker\" /><List id=\"list\">\(rows)</List></VStack>")
        defer { page.closeWindow() }
        await page.change([.scrollIntoView(nodeID: try page.node("400").id)])
        let clipView = try #require(page.tableView?.enclosingScrollView?.contentView)
        let position = try #require(await waitUntilStill { clipView.bounds.minY })
        #expect(position > 0)

        let row = FyreSubtreeNode(id: 900_000, kind: .element, tagName: "Stateful", attributes: ["id": "500"])
        await page.change([
            .insertSubtree(parentID: try page.node("list").id, previousSiblingID: try page.node("499").id, node: row),
        ])
        await page.expectRows(501)
        #expect(abs(clipView.bounds.minY - position) < 1)
        await page.engine.shutdown()
    }

    /// Rows and sections that take turns. All of them fit into the window.
    private func pageWithSections(in container: String) async throws -> ListPage {
        let page = try await ListPage("""
        <VStack>
            <Stateful id="marker" />
            <\(container) id="container">
                <Stateful id="0" /><Stateful id="1" />
                <Section><Text template="header">Header</Text><Stateful id="2" /><Stateful id="3" /></Section>
                <Stateful id="4" /><Stateful id="5" />
                <Section><Stateful id="6" /></Section>
                <Stateful id="7" />
            </\(container.prefix { $0 != " " })>
        </VStack>
        """, height: 960)
        await page.change([])
        try #require(page.states.labels.count == 9)
        return page
    }

    /// A `<Section>` with one row.
    private func section(_ id: FyreNodeID, holding attributes: [String: String]) -> FyreSubtreeNode {
        let row = FyreSubtreeNode(id: id + 1, kind: .element, tagName: "Stateful", attributes: attributes)
        return FyreSubtreeNode(id: id, kind: .element, tagName: "Section", children: [row])
    }

    @Test("A row is selected by its tag or its id")
    func selection() async throws {
        let page = try await ListPage("""
        <List id="list" selectionMode="single">
            <Text id="a">A</Text>
            <Group><Text id="b" tag="tag-b">B</Text></Group>
            <Text id="c" value="value-c" style="tag('style-c')">C</Text>
        </List>
        """)
        defer { page.closeWindow() }
        await page.expectRows(3)
        let table = try #require(page.tableView)
        for (row, value) in ["a", "tag-b", "c"].enumerated() {
            table.selectRowIndexes([row], byExtendingSelection: false)
            let isSelected = await waitUntil {
                (try? page.node("list"))?.controlState == .selection(values: [value])
            }
            #expect(isSelected, "row \(row)")
        }
        await page.engine.shutdown()
    }

    @Test("A row inside a <DisclosureGroup> is selected by its own tag, as in SwiftUI")
    func selectionInDisclosureGroups() async throws {
        let page = try await ListPage("""
        <List id="list" selectionMode="single">
            <DisclosureGroup tag="folder" isExpanded="true">
                <Text template="label">Folder</Text>
                <Text id="a">A</Text>
                <Text>B</Text>
                <Group><Text id="c">C</Text><Text>D</Text></Group>
                <Section><Text id="e">E</Text></Section>
                <DisclosureGroup id="inner" isExpanded="true">
                    <Text template="label">Inner</Text>
                    <Text id="g">G</Text>
                </DisclosureGroup>
            </DisclosureGroup>
            <DisclosureGroup isExpanded="true">
                <Text template="label">No tag</Text>
                <Text id="h">H</Text>
            </DisclosureGroup>
            <Text id="z">Z</Text>
        </List>
        """)
        defer { page.closeWindow() }
        let stock = StockSelection()
        let window = HostedWindow(StockOutline(stock: stock), size: CGSize(width: 320, height: 480))
        defer { window.close() }
        let count = try #require(await waitUntilStill {
            window.layout()
            return firstTable(in: window.hosting)?.numberOfRows
        })
        await page.expectRows(count)
        let stockTable = try #require(firstTable(in: window.hosting))
        let pageTable = try #require(page.tableView)
        let expected = try #require(await settledDrawing { window.draw() })
        let actual = await settledDrawing(expected: expected) { page.drawing }
        #expect(actual?.looksLike(expected) == true, "The rows look as in SwiftUI")
        var pageValues: [String] {
            if case .selection(let values)? = try? page.node("list").controlState { values } else { [] }
        }

        var values: Set<String> = []
        for row in 0..<count {
            stockTable.deselectAll(nil)
            pageTable.deselectAll(nil)
            #expect(await waitUntil { stock.value == nil && pageValues.isEmpty }, "row \(row)")
            stockTable.selectRowIndexes([row], byExtendingSelection: false)
            pageTable.selectRowIndexes([row], byExtendingSelection: false)
            _ = await waitUntilStill { "\(stock.value ?? "") \(pageValues)" }
            #expect(pageValues == [stock.value].compactMap(\.self), "row \(row)")
            if let value = stock.value { values.insert(value) }
        }
        #expect(values == ["folder", "a", "c", "e", "inner", "g", "h", "z"])
        await page.engine.shutdown()
    }
}

/// The table of `sectionsOfATable`, written in Swift.
private struct StockSections: View {
    private struct Person: Identifiable { let id: String }

    var body: some View {
        SwiftUI.Table(of: Person.self) {
            SwiftUI.TableColumn("Name") { (person: Person) in SwiftUI.Text(person.id) }
        } rows: {
            SwiftUI.TableRow(Person(id: "Ada"))
            SwiftUI.Section("Navy") {
                SwiftUI.TableRow(Person(id: "Grace"))
                SwiftUI.TableRow(Person(id: "Jean"))
            }
            SwiftUI.Section { SwiftUI.TableRow(Person(id: "Alan")) }
            SwiftUI.Section("Empty") { SwiftUI.ForEach([Person]()) { SwiftUI.TableRow($0) } }
            SwiftUI.Section(isExpanded: .constant(false)) {
                SwiftUI.TableRow(Person(id: "Edith"))
            } header: {
                SwiftUI.Text("Closed")
            }
        }
    }
}

/// Shows as many views as its `count` says.
private struct Views: View {
    let node: FyreNode

    var body: some View {
        ForEach(0..<(node.attributeValue(for: "count").flatMap(Int.init) ?? 0), id: \.self) { SwiftUI.Text("\($0)") }
    }
}

/// Says with its attributes what people can do with its row.
private struct Styled: View {
    let node: FyreNode

    private func isTrue(_ name: String) -> Bool { node.attributeValue(for: name) == "true" }

    var body: some View {
        SwiftUI.Text("Styled")
            .tag(node.attributeValue(for: "tag") ?? node.explicitID ?? "")
            .deleteDisabled(isTrue("deleteDisabled"))
            .moveDisabled(isTrue("moveDisabled"))
            .selectionDisabled(isTrue("selectionDisabled"))
    }
}

/// What the `<Stateful>` rows show, by their `id`.
@MainActor
private final class States {
    private var identities: [String: UUID] = [:]
    private(set) var labels: [String: String] = [:]
    private var recreated: Set<String> = []

    func show(_ id: String, _ label: String, identity: UUID) {
        if let old = identities.updateValue(identity, forKey: id), old != identity { recreated.insert(id) }
        labels[id] = label
    }

    /// The rows that SwiftUI has built again as new views since the last call.
    func takeRecreated() -> [String] {
        defer { recreated = [] }
        return recreated.sorted()
    }
}

private struct Stateful: View {
    let node: FyreNode
    let states: States

    @State private var identity = UUID()

    var body: some View {
        let label = node.attributeValue(for: "label") ?? ""
        states.show(node.explicitID ?? "", label, identity: identity)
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
    private var changes = 0

    init(_ vml: String, height: CGFloat = 480) async throws {
        let registry = FyreElementRegistry.standard()
        let states = states
        registry.registerView("Stateful") { Stateful(node: $0, states: states) }
        registry.registerView("Views") { Views(node: $0) }
        registry.registerView("Styled") { Styled(node: $0) }
        registry.registerView("Swiped") { _ in SwiftUI.Text("Swiped").swipeActions { SwiftUI.Button("Reply") {} } }
        engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        self.session = session
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)),
        ])
        let hasLoaded = await waitUntil { session.store.root != nil }
        try #require(hasLoaded)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: height))
    }

    /// Changes the page and waits until everything that has happened so far shows. It needs a `<Stateful id="marker">`.
    func change(_ ops: [RenderOp]) async {
        host.emitOps(tabID: session.id, ops: ops)
        // What the change sets off on screen is done before the second one of the marker shows.
        for _ in 0..<2 {
            changes += 1
            let label = "\(changes)"
            #expect(throws: Never.self) { try change("marker", "label", to: label) }
            let isShown = await waitUntil {
                window.layout()
                return states.labels["marker"] == label
            }
            #expect(isShown)
        }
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
    func selectEachRow(_ count: Int? = nil) async throws {
        let table = try #require(tableView)
        for row in 0..<(count ?? table.numberOfRows) {
            table.selectRowIndexes([row], byExtendingSelection: false)
            _ = await waitUntilStill { self.selected.count }
        }
    }

    /// What people have selected, in order.
    var selected: [String] {
        host.recordedInputs.flatMap {
            guard case .editControl(_, .selection(let values), _, _, _) = $0.event else { return [String]() }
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

    func makeFirstResponder(_ view: NSView) {
        window.window.makeFirstResponder(view)
    }

    var tableView: NSTableView? { find(NSTableView.self) }

    var drawing: Drawing? { window.draw() }

    /// The first AppKit view of this type.
    func find<V: NSView>(_ type: V.Type) -> V? {
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let match = view as? V { return match }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }
}

/// What people have selected in ``StockOutline``.
@MainActor
@Observable
private final class StockSelection {
    var value: String?
}

/// The rows of the test of the selection in groups, in SwiftUI alone.
private struct StockOutline: View {
    @Bindable var stock: StockSelection

    var body: some View {
        SwiftUI.List(selection: $stock.value) {
            SwiftUI.DisclosureGroup(isExpanded: .constant(true)) {
                SwiftUI.Text("A").tag("a")
                SwiftUI.Text("B")
                SwiftUI.Group {
                    SwiftUI.Text("C").tag("c")
                    SwiftUI.Text("D")
                }
                SwiftUI.Section {
                    SwiftUI.Text("E").tag("e")
                }
                SwiftUI.DisclosureGroup(isExpanded: .constant(true)) {
                    SwiftUI.Text("G").tag("g")
                } label: {
                    SwiftUI.Text("Inner")
                }
                .tag("inner")
            } label: {
                SwiftUI.Text("Folder")
            }
            .tag("folder")
            SwiftUI.DisclosureGroup(isExpanded: .constant(true)) {
                SwiftUI.Text("H").tag("h")
            } label: {
                SwiftUI.Text("No tag")
            }
            SwiftUI.Text("Z").tag("z")
        }
    }
}

@MainActor
private func firstTable(in view: NSView) -> NSTableView? {
    view as? NSTableView ?? view.subviews.lazy.compactMap { firstTable(in: $0) }.first
}
#endif
