#if os(macOS)
import AppKit
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport
import SwiftUI
import Synchronization
import Testing

/// What the user of a Mac can do with a row of a table. A page does what a table written in Swift does.
@MainActor
@Suite("Table rows", .oneAtATime)
struct TableRowTests {
    @Test("A secondary click on a row shows the context menu of its style, and its items press their buttons")
    func contextMenu() async throws {
        let stock = try await StockRows()
        let page = try await RowPage()
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        let stockTitles = stockTable.menu(ofRow: 0)?.items.map(\.title)
        let menu = try #require(pageTable.menu(ofRow: 0))
        #expect(menu.items.map(\.title) == stockTitles)
        menu.performActionForItem(at: 0)
        #expect(await waitUntil { page.heard.map(\.name) == ["click"] }, "\(page.heard)")
        menu.delegate?.menuDidClose?(menu)
        for row in 1..<3 {
            #expect(pageTable.menu(ofRow: row)?.items.map(\.title) == stockTable.menu(ofRow: row)?.items.map(\.title))
        }
        stock.close()
        await page.close()
    }

    @Test("A row can be dragged with draggable and with itemProvider")
    func drag() async throws {
        let stock = try await StockRows()
        let page = try await RowPage()
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        for row in 0..<3 {
            #expect(pageTable.dragged(row: row) == stockTable.dragged(row: row), "row \(row)")
        }
        #expect(pageTable.dragged(row: 0) == "an apple")
        stock.close()
        await page.close()
    }

    @Test("A row with dropDestination takes texts and files that are dropped on it, and no other row does")
    func drop() async throws {
        let stock = try await StockRows()
        let page = try await RowPage()
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        var drags: [Drag] = []
        defer { for drag in drags { drag.draggingPasteboard.releaseGlobally() } }
        for row in 0..<3 {
            let (stockDrag, stockTakes) = stockTable.drop(["a card" as NSString], onRow: row)
            let (pageDrag, pageTakes) = pageTable.drop(["a card" as NSString], onRow: row)
            drags += [stockDrag, pageDrag].compactMap(\.self)
            #expect(pageTakes == stockTakes, "row \(row)")
        }
        #expect(await waitUntil { stock.log.entries == [#"drop ["a card"]"#] }, "\(stock.log.entries)")
        #expect(await waitUntil { page.dropped.map(\.text) == [["a card"]] }, "\(page.heard)")

        let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-test-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "note.txt")
        try Data("Hello".utf8).write(to: file)
        let (fileDrag, takesFile) = pageTable.drop([file as NSURL], onRow: 0)
        drags += [fileDrag].compactMap(\.self)
        #expect(takesFile)
        #expect(await waitUntil { page.dropped.last?.files.map(\.name) == ["note.txt"] }, "\(page.heard)")
        stock.close()
        await page.close()
    }

    @Test("A row with onHover reports the pointer over it")
    func hover() async throws {
        let stock = try await StockRows()
        let page = try await RowPage()
        let (stockTable, pageTable) = (try stock.table(), try page.table())
        page.window.movePointer(toRow: 0, of: pageTable)
        #expect(await waitUntil { page.hovered == [true] }, "\(page.heard)")
        page.window.movePointer(toRow: nil, of: pageTable)
        #expect(await waitUntil { page.hovered == [true, false] }, "\(page.heard)")
        stock.window.movePointer(toRow: 0, of: stockTable)
        #expect(await waitUntil { stock.log.entries == ["hover true"] }, "\(stock.log.entries)")
        stock.window.movePointer(toRow: nil, of: stockTable)
        #expect(await waitUntil { stock.log.entries == ["hover true", "hover false"] }, "\(stock.log.entries)")
        stock.close()
        await page.close()
    }

    @Test("A row says what SwiftUI cannot do with a row of a table, and does not do it")
    func unsupported() async throws {
        let diagnostics = try await captureDiagnostics {
            let page = try await RowPage(apple: """
            contextMenu(menu: :menu); draggable('x', preview: :menu); dropDestination(action: dropped, isTargeted: targeted)
            """)
            let table = try page.table()
            #expect(table.menu(ofRow: 0)?.items.isEmpty ?? true)
            #expect(table.dragged(row: 0) == nil)
            let (drag, takes) = table.drop(["a card" as NSString], onRow: 0)
            drag?.draggingPasteboard.releaseGlobally()
            #expect(!takes)
            await page.close()
        }
        let messages = Set(diagnostics.filter { $0.code == "FYRE-MOD-002" }.map(\.message))
        #expect(messages.count == 3, "\(messages)")
    }
}

private struct StockRow: Identifiable {
    let id: String
}

/// The table of `RowPage`, written in Swift.
@MainActor
private final class StockRows {
    final class Log { var entries: [String] = [] }

    struct Content: View {
        let log: Log

        var body: some View {
            Table(of: StockRow.self) {
                TableColumn("Name") { (row: StockRow) in Text(row.id) }
            } rows: {
                TableRow(StockRow(id: "apple"))
                    .contextMenu { Button("Delete") {} }
                    .draggable("an apple")
                    .dropDestination(for: String.self) { log.entries.append("drop \($0)") }
                    .onHover { log.entries.append("hover \($0)") }
                TableRow(StockRow(id: "pear")).itemProvider { NSItemProvider(object: "a pear" as NSString) }
                TableRow(StockRow(id: "plum"))
            }
        }
    }

    let log = Log()
    let window: HostedWindow<Content>

    init() async throws {
        window = HostedWindow(Content(log: log), size: CGSize(width: 400, height: 200))
        #expect(await waitUntil { self.window.window.tableView?.numberOfRows == 3 })
    }

    func table() throws -> NSTableView { try #require(window.window.tableView) }

    func close() { window.close() }
}

/// A page with a table in a window, and the engine that has sent it.
@MainActor
private final class RowPage {
    struct Event {
        let name, detail: String
    }

    struct Dropped: Decodable {
        struct File: Decodable { let name: String }
        let files: [File]
        let text: [String]
    }

    let window: HostedWindow<FyreView>
    private let engine: FyreEngine
    private let events = Mutex<[Event]>([])

    init(
        apple: String = "contextMenu(menuItems: :menu); draggable('an apple'); dropDestination(action: dropped); "
            + "onHover(perform: hovered)"
    ) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <Table>
            <TableColumn title="Name" />
            <TableRow id="apple" style="\(apple)">
                <Text>apple</Text>
                <Button template="menu">Delete</Button>
            </TableRow>
            <TableRow id="pear" style="itemProvider('a pear')"><Text>pear</Text></TableRow>
            <TableRow id="plum"><Text>plum</Text></TableRow>
        </Table>
        """)
        engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 200))
        host.onInput { [weak self] _, _, event in
            switch event {
            case .activate: self?.events.withLock { $0.append(Event(name: "click", detail: "")) }
            case .customEvent(_, let name, let detail, _):
                if name == "dropped" || name == "hovered" {
                    self?.events.withLock { $0.append(Event(name: name, detail: detail ?? "")) }
                }
            default: break
            }
        }
        #expect(await waitUntil { self.window.window.tableView?.numberOfRows == 3 })
    }

    var heard: [Event] { events.withLock(\.self) }

    var dropped: [Dropped] {
        heard.filter { $0.name == "dropped" }
            .compactMap { try? JSONDecoder().decode(Dropped.self, from: Data($0.detail.utf8)) }
    }

    /// What the page has heard of the pointer: whether it is over the row.
    var hovered: [Bool] {
        heard.filter { $0.name == "hovered" }.map { $0.detail.contains("true") }
    }

    func table() throws -> NSTableView { try #require(window.window.tableView) }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

extension HostedWindow {
    /// Moves the pointer to the middle of a row of the table, or away from the window.
    fileprivate func movePointer(toRow row: Int?, of table: NSTableView) {
        guard let row, let frameView = window.contentView?.superview else { return movePointer(to: nil) }
        let point = table.middle(ofRow: row)
        movePointer(to: CGPoint(x: point.x, y: frameView.bounds.height - point.y))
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

extension NSTableView {
    /// The middle of a row, in the coordinates of its window.
    fileprivate func middle(ofRow row: Int) -> NSPoint {
        let rect = rect(ofRow: row)
        return convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    /// The menu of a secondary click on a row.
    fileprivate func menu(ofRow row: Int) -> NSMenu? {
        guard let window, let click = NSEvent.mouseEvent(
            with: .rightMouseDown, location: middle(ofRow: row), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return nil }
        let menu = menu(for: click)
        if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
        return menu
    }

    /// The text that a drag of a row puts on the pasteboard. SwiftUI shows a table as an outline view.
    fileprivate func dragged(row: Int) -> String? {
        guard let outline = self as? NSOutlineView, let item = outline.item(atRow: row),
              let writer = outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: item) else { return nil }
        let pasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([writer])
        return pasteboard.string(forType: .string)
    }

    /// Drops something on a row, and says whether the table takes it. The caller releases the pasteboard of the drag
    /// later, because SwiftUI loads what is on it after the drop.
    fileprivate func drop(_ items: [any NSPasteboardWriting], onRow row: Int) -> (Drag?, Bool) {
        guard let outline = self as? NSOutlineView, let window, let source = outline.dataSource,
              let item = outline.item(atRow: row) else { return (nil, false) }
        let drag = Drag(of: items, in: window)
        let child = NSOutlineViewDropOnItemIndex
        let operation = source.outlineView?(outline, validateDrop: drag, proposedItem: item, proposedChildIndex: child)
        guard let operation, !operation.isEmpty else { return (drag, false) }
        return (drag, source.outlineView?(outline, acceptDrop: drag, item: item, childIndex: child) == true)
    }
}
#endif
