#if os(macOS)
import AppKit
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport
import SwiftUI
import Synchronization
import Testing

/// What the user of a Mac can do to the columns of a table. A page does what a table written in Swift does.
@MainActor
@Suite("Table columns", .oneAtATime)
struct TableColumnTests {
    @Test("A column that the user moves stays there, and the page hears where it is")
    func moved() async throws {
        let stock = try await StockTable(isCustomizable: true)
        let page = try await Page(#"columnCustomization="""#)
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        #expect(columns(pageTable) == columns(stockTable))
        #expect((pageTable.headerView?.menu == nil) == (stockTable.headerView?.menu == nil))

        // SwiftUI also writes the widths when the table appears, so the page hears them as the app does.
        let before = stock.model.customization
        stockTable.moveColumn(0, toColumn: 2)
        pageTable.moveColumn(0, toColumn: 2)
        #expect(await waitUntil { stock.model.customization != before })
        #expect(await waitUntil { (try? page.values.last.map(Self.customization)) == stock.model.customization })
        await page.settle()
        // The page has written nothing back, and the column stays where the user has put it.
        #expect(try page.values.last.map(Self.customization) == stock.model.customization)
        #expect(columns(pageTable) == columns(stockTable))
        stock.close()
        await page.close()
    }

    @Test("The value of the page arranges the columns")
    func arranged() async throws {
        let stock = try await StockTable(isCustomizable: true)
        let stockTable = try stock.table()
        let original = columns(stockTable)
        stockTable.moveColumn(0, toColumn: 2)
        #expect(await waitUntil { stock.model.customization != TableColumnCustomization() })
        let value = stock.model.customization.json
        let moved = columns(stockTable)

        let page = try await Page("columnCustomization='\(value)'")
        let pageTable = try page.table()
        #expect(await waitUntil { columns(pageTable) == moved }, "\(columns(pageTable))")
        #expect(page.values == [])
        stock.model.customization = TableColumnCustomization()
        page.set("columnCustomization", to: "")
        #expect(await waitUntil { columns(pageTable) == original && columns(stockTable) == original }, "\(columns(pageTable))")
        await page.settle()
        #expect(try page.values.last.map(Self.customization) ?? TableColumnCustomization() == stock.model.customization)
        stock.close()
        await page.close()
    }

    @Test("Without columnCustomization, the user cannot arrange the columns, and the page hears nothing")
    func notCustomizable() async throws {
        let stock = try await StockTable(isCustomizable: false)
        let page = try await Page("")
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        #expect(columns(pageTable) == columns(stockTable))
        #expect((pageTable.headerView?.menu == nil) == (stockTable.headerView?.menu == nil))
        #expect(pageTable.allowsColumnReordering == stockTable.allowsColumnReordering)
        pageTable.moveColumn(0, toColumn: 2)
        await page.settle()
        #expect(page.values == [])
        stock.close()
        await page.close()
    }

    /// The title of each column, and whether it is hidden or has a fixed width.
    private func columns(_ table: NSTableView) -> [String] {
        table.tableColumns.map { column in
            "\(column.title)\(column.isHidden ? " hidden" : "")\(column.resizingMask.isEmpty ? " fixed" : "")"
        }
    }

    private static func customization(_ json: String) throws -> TableColumnCustomization<StockRow> {
        try JSONDecoder().decode(TableColumnCustomization<StockRow>.self, from: Data(json.utf8))
    }
}

private struct StockRow: Identifiable {
    let id: String
}

extension TableColumnCustomization<StockRow> {
    fileprivate var json: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// The table of `Page`, written in Swift.
@MainActor
private final class StockTable {
    @Observable final class Model {
        var customization = TableColumnCustomization<StockRow>()
    }

    struct Content: View {
        let model: Model
        let isCustomizable: Bool

        var body: some View {
            if isCustomizable {
                Table(of: StockRow.self, columnCustomization: Bindable(model).customization) { columns } rows: { rows }
            } else {
                Table(of: StockRow.self) { columns } rows: { rows }
            }
        }

        @TableColumnBuilder<StockRow, Never>
        private var columns: some TableColumnContent<StockRow, Never> {
            TableColumn("Name") { (_: StockRow) in Text("Apple") }.customizationID("name")
            TableColumn("Amount") { (_: StockRow) in Text("1") }.customizationID("amount").defaultVisibility(.hidden)
            TableColumn("Note") { (_: StockRow) in Text("Fresh") }
                .customizationID("note").disabledCustomizationBehavior(.resize)
        }

        private var rows: some TableRowContent<StockRow> {
            TableRow(StockRow(id: "apple"))
        }
    }

    let model = Model()
    private let window: HostedWindow<Content>

    init(isCustomizable: Bool) async throws {
        window = HostedWindow(Content(model: model, isCustomizable: isCustomizable), size: CGSize(width: 500, height: 200))
        #expect(await waitUntil { self.window.window.tableView?.numberOfRows == 1 })
    }

    func table() throws -> NSTableView { try #require(window.window.tableView) }

    func close() { window.close() }
}

/// A page with a table in a window, and the engine that has sent it.
@MainActor
private final class Page {
    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let heard = Mutex<[String]>([])
    private var count = 0

    init(_ attributes: String) async throws {
        host.registerRoute("/", vml: """
        <VStack>
            <Table id="it" \(attributes)>
                <TableColumn title="Name" style="customizationID('name')" />
                <TableColumn title="Amount" style="customizationID('amount'); defaultVisibility(.hidden)" />
                <TableColumn title="Note" style="customizationID('note'); disabledCustomizationBehavior(.resize)" />
                <TableRow id="apple"><Text>Apple</Text><Text>1</Text><Text>Fresh</Text></TableRow>
            </Table>
            <Text id="text">0</Text>
        </VStack>
        """)
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 500, height: 200))
        host.onInput { [weak self] _, _, event in
            guard case .customEvent(_, "change", let detail, _) = event else { return }
            self?.heard.withLock { $0.append(detail ?? "") }
        }
        #expect(await waitUntil { self.window.window.tableView?.numberOfRows == 1 })
    }

    /// The values of the `change` events of `columnCustomization`.
    var values: [String] {
        struct Detail: Decodable { let attribute, value: String }
        return heard.withLock(\.self).compactMap { try? JSONDecoder().decode(Detail.self, from: Data($0.utf8)) }
            .filter { $0.attribute == "columnCustomization" }.map(\.value)
    }

    func table() throws -> NSTableView { try #require(window.window.tableView) }

    func set(_ name: String, to value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: element("it")?.id ?? 0, name: name, value: value)])
    }

    /// Waits until everything that the engine has sent shows.
    func settle() async {
        count += 1
        let text = "\(count)", marker = element("text")
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: marker?.children.first?.id ?? 0, text: text)])
        #expect(await waitUntil { self.session.geometry.renderedText(for: marker?.id ?? 0) == text })
    }

    private func element(_ id: String) -> FyreSubtreeNode? {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == id { return node }
            nodes += node.children
        }
        return nil
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

extension NSWindow {
    /// The first table in the window.
    fileprivate var tableView: NSTableView? {
        var views = [contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? NSTableView { return view }
            views += view.subviews
        }
        return nil
    }
}
#endif
