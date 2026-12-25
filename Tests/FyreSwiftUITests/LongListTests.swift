#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A collection of 10,000 rows may only build the rows near the screen (client-spec 10.4).
///
/// Each row holds a `<Row>` element of the test's own, and two things are counted. A row is *built* when the
/// body of its `NodeView` runs, which calls the registered builder of `<Row>`. A row is *drawn* when the body
/// of the element's own view runs. Both have to stay within the limit.
@Suite("Long Lists", .oneAtATime)
@MainActor
struct LongListTests {
    private static let rowCount = 10_000
    /// The window shows fewer than 20 rows.
    private static let limit = 100

    @Test("<List> builds only the rows near the screen", arguments: [
        LongPage.Collection.list, .reorderable, .rowsAndSection, .section, .group, .webForm,
    ])
    fileprivate func list(_ collection: LongPage.Collection) async throws {
        // On macOS 27.0, also a list of SwiftUI needs a second for each change of 10,000 rows that are `reorderable()`.
        let page = try await LongPage(collection, rowCount: collection == .reorderable ? 1_000 : Self.rowCount)
        defer { page.closeWindow() }

        let appeared = try await page.appear()
        #expect(appeared.drawn >= 10)
        // SwiftUI asks the first 300 rows for their styles, also in a list written in Swift.
        expectFew(appeared, "appearing", limit: collection == .styledRows ? 400 : Self.limit)
        // On macOS 27.0, SwiftUI asks all rows that are `reorderable()`, also in a list written in Swift.
        let asksAllRows = if #available(macOS 27.3, *) { false } else if #available(macOS 27, *) { collection == .reorderable } else { false }
        // Each row has a style of its own, so the parser knows how many rows have been asked.
        #expect(asksAllRows || page.engine.modifierParser.cacheCount <= 400)

        let changed = try await page.changeFirstRow()
        expectFew(changed, "changing a row")

        let added = try await page.addRow()
        expectFew(added, "adding a row")
        // Without building them, SwiftUI can still go through the views of all rows. That takes seconds.
        #expect(added.time < .milliseconds(500))

        let hidden = try await page.hideRow()
        expectFew(hidden, "hiding a row")
        #expect(hidden.time < .milliseconds(500))

        // On macOS 27.0, `ScrollViewProxy` cannot scroll a list with `reorderContainer`, also in SwiftUI alone.
        let canScroll = if #available(macOS 27.3, *) { true } else { collection != .reorderable }
        if canScroll {
            let scrolled = try await page.scrollToEnd()
            expectFew(scrolled, "scrolling to the end")
        }

        await page.engine.shutdown()
    }

    @Test("<List> builds only the rows near the screen if people can move them between its sections")
    func movableRows() async throws {
        let page = try await LongPage(.movableRowsAndSection, rowCount: 1_000)
        defer { page.closeWindow() }

        let appeared = try await page.appear()
        #expect(appeared.drawn >= 10)
        expectFew(appeared, "appearing")

        let changed = try await page.changeFirstRow()
        expectFew(changed, "changing a row")

        let added = try await page.addRow()
        expectFew(added, "adding a row")

        await page.engine.shutdown()
    }

    @Test("<Table> builds only the rows near the screen")
    func table() async throws {
        let page = try await LongPage(.table, rowCount: Self.rowCount)
        defer { page.closeWindow() }

        let appeared = try await page.appear()
        #expect(appeared.drawn >= 10)
        expectFew(appeared, "appearing")
        // Without this, the checks that rows were not read again could not fail.
        #expect(appeared.readEveryTableRow)

        let changed = try await page.changeFirstRow()
        expectFew(changed, "changing a row")
        #expect(!changed.readEveryTableRow)

        let selected = try await page.selectRow(3)
        expectFew(selected, "selecting a row")
        #expect(!selected.readEveryTableRow, "selecting a row: all \(Self.rowCount) rows were read again")

        // SwiftUI's table needs the identity of every row, so adding one may read them all.
        let added = try await page.addRow()
        expectFew(added, "adding a row")

        let scrolled = try await page.scrollToEnd()
        expectFew(scrolled, "scrolling to the end")

        await page.engine.shutdown()
    }

    @Test("<LazyVStack> builds only the rows near the screen")
    func lazyVStack() async throws {
        let page = try await LongPage(.lazyVStack, rowCount: Self.rowCount)
        defer { page.closeWindow() }

        let appeared = try await page.appear()
        #expect(appeared.drawn >= 10)
        expectFew(appeared, "appearing")

        let changed = try await page.changeFirstRow()
        expectFew(changed, "changing a row")

        let added = try await page.addRow()
        expectFew(added, "adding a row")

        let scrolled = try await page.scrollToEnd()
        expectFew(scrolled, "scrolling to the end")

        await page.engine.shutdown()
    }

    private func expectFew(
        _ counts: RowCounts,
        _ situation: String,
        limit: Int = limit,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(
            max(counts.built, counts.drawn) <= limit,
            "\(situation): \(counts.built) rows were built and \(counts.drawn) drawn",
            sourceLocation: sourceLocation
        )
    }
}

private struct RowCounts {
    /// The processor time up to the moment when the screen is up to date.
    let time: Duration
    let built: Int
    let drawn: Int
    /// Whether `<Table>` went through all its rows. That makes no views, so the other counts do not show it.
    let readEveryTableRow: Bool
}

/// What has happened to the rows since the last reset.
@MainActor
private final class RowCounter {
    var built: Set<FyreNodeID> = []
    var drawn: Set<FyreNodeID> = []
    var labels: [FyreNodeID: String] = [:]
    var readEveryTableRow = false

    func reset() {
        built = []
        drawn = []
        readEveryTableRow = false
    }
}

/// The view of the `<Row>` element.
private struct CountedRow: View {
    let node: FyreNode
    let counter: RowCounter

    var body: some View {
        let label = node.attributeValue(for: "label") ?? ""
        counter.drawn.insert(node.id)
        counter.labels[node.id] = label
        return SwiftUI.Text(label).frame(height: 20)
    }
}

/// A page with a long collection in a real window.
@MainActor
private final class LongPage {
    enum Collection {
        case list, reorderable, table, lazyVStack
        /// A `<List>` with a `<Section>` in front of the rows.
        case rowsAndSection, movableRowsAndSection
        /// A `<List>` with a single child that holds the rows.
        case section, group, webForm
        /// A `<List>` whose rows have a style in their Swift code.
        case styledRows
    }

    private static let size = CGSize(width: 320, height: 400)

    let engine: FyreEngine
    private let collection: Collection
    private var rowCount: Int
    private let counter = RowCounter()
    private let host = ProgrammaticMockHost()
    private let session: FyreTabSession
    private var window: HostedWindow<FyreView>?
    private var observer: UUID?

    /// The parent of the rows.
    private let collectionID: FyreNodeID = 3

    init(_ collection: Collection, rowCount: Int) async throws {
        self.collection = collection
        self.rowCount = rowCount

        let registry = FyreElementRegistry.standard()
        let counter = counter
        registry.registerView("Row") { node in
            counter.built.insert(node.id)
            return CountedRow(node: node, counter: counter)
        }
        registry.registerView("StyledRow") { node in
            counter.built.insert(node.id)
            return CountedRow(node: node, counter: counter).listRowBackground(SwiftUI.Color.red).deleteDisabled(true)
        }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()

        host.emitOps(tabID: session.id, ops: [.resetDocument(root: document())])
        let arrived = await waitUntil { self.session.store.node(for: self.outerID(rowCount - 1)) != nil }
        try #require(arrived)
    }

    func appear() async throws -> RowCounts {
        // Two rows of the `<Table>` share an id. It warns about that each time it reads its rows, once the
        // earlier warnings are forgotten.
        observer = FyreDiagnostics.addObserver { [counter] event in
            if event.message.hasPrefix("Two <TableRow>") {
                counter.readEveryTableRow = true
            }
        }
        return try await count {
            window = HostedWindow(FyreView(session: session), size: Self.size)
        } until: {
            !self.counter.drawn.isEmpty
        }
    }

    func changeFirstRow() async throws -> RowCounts {
        try await count {
            host.emitOps(tabID: session.id, ops: [relabelFirstRow("Changed")])
        } until: {
            self.firstRowShows("Changed")
        }
    }

    /// Adds a row at the end. The first row changes in the same commit, which shows when the screen is up to date.
    func addRow() async throws -> RowCounts {
        let index = rowCount
        rowCount += 1
        // On a Mac a `<Section>` also has a row for its header.
        let rowsBefore = tableView?.numberOfRows ?? 0
        return try await count {
            host.emitOps(tabID: session.id, ops: [
                .insertSubtree(parentID: collectionID, previousSiblingID: outerID(index - 1), node: row(index)),
                relabelFirstRow("Added"),
            ])
        } until: {
            self.firstRowShows("Added")
                && (self.collection == .lazyVStack || self.tableView?.numberOfRows == rowsBefore + 1)
        }
    }

    /// Hides a row that is on the screen.
    func hideRow() async throws -> RowCounts {
        let rowsBefore = tableView?.numberOfRows ?? 0
        return try await count {
            host.emitOps(tabID: session.id, ops: [
                .setAttribute(nodeID: outerID(3), name: "hidden", value: ""),
                relabelFirstRow("Hidden"),
            ])
        } until: {
            self.firstRowShows("Hidden") && self.tableView?.numberOfRows == rowsBefore - 1
        }
    }

    /// Selects a row of the `<Table>` as a click would, then changes the first row to see the screen catch up.
    func selectRow(_ index: Int) async throws -> RowCounts {
        let table = try #require(tableView)
        return try await count {
            table.selectRowIndexes([index], byExtendingSelection: false)
            host.emitOps(tabID: session.id, ops: [relabelFirstRow("Selected")])
        } until: {
            self.firstRowShows("Selected")
                && self.session.store.node(for: self.collectionID)?.controlState == .selection(values: ["row-\(index)"])
        }
    }

    /// Scrolls to what is inside the last row, which has not been built yet.
    func scrollToEnd() async throws -> RowCounts {
        let last = elementID(rowCount - 1)
        return try await count {
            host.emitMeasurement(tabID: session.id, mode: .untilStopped)
            host.emitOps(tabID: session.id, ops: [.scrollIntoView(nodeID: last, anchor: .bottom, animated: false)])
        } until: {
            guard let window = self.window, let box = self.session.geometry.layoutBox(for: last) else { return false }
            return self.counter.drawn.contains(last) && box.y >= 0 && box.y < window.window.frame.height
        }
    }

    func closeWindow() {
        if let observer {
            FyreDiagnostics.removeObserver(observer)
        }
        window?.close()
    }

    /// Counts what `action` causes, up to the moment when nothing more happens.
    private func count(_ action: () -> Void, until isDone: @MainActor () -> Bool) async throws -> RowCounts {
        counter.reset()
        FyreDiagnostics.resetDeduplication()
        var happened = false
        let time = await processorTime {
            action()
            happened = await waitUntil {
                window?.layout()
                return isDone()
            }
        }
        try #require(happened)
        let still = await waitUntilStill { self.counter.built.count + self.counter.drawn.count }
        try #require(still != nil)
        return RowCounts(
            time: time,
            built: counter.built.count,
            drawn: counter.drawn.count,
            readEveryTableRow: counter.readEveryTableRow
        )
    }

    private var tableView: NSTableView? {
        var views: [NSView] = window.map { [$0.hosting] } ?? []
        while let view = views.popLast() {
            if let table = view as? NSTableView {
                return table
            }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }

    private func relabelFirstRow(_ label: String) -> RenderOp {
        .setAttribute(nodeID: elementID(0), name: "label", value: label)
    }

    private func firstRowShows(_ label: String) -> Bool {
        counter.labels[elementID(0)] == label
    }

    /// The node that is a direct child of the collection.
    private func outerID(_ index: Int) -> FyreNodeID {
        FyreNodeID(1_000 + index)
    }

    /// The `<Row>` element of a row.
    private func elementID(_ index: Int) -> FyreNodeID {
        collection == .table ? FyreNodeID(100_000 + index) : outerID(index)
    }

    private func row(_ index: Int) -> FyreSubtreeNode {
        guard collection == .table else {
            return FyreSubtreeNode(
                id: elementID(index),
                kind: .element,
                tagName: collection == .styledRows ? "StyledRow" : "Row",
                attributes: ["id": "row-\(index)", "label": "Row \(index)", "style": "zIndex(\(index))"]
            )
        }
        // The two rows that share an id are far from the screen.
        let isTwin = index == 9_998 || index == 9_999
        let cell = FyreSubtreeNode(
            id: elementID(index),
            kind: .element,
            tagName: "Row",
            attributes: ["label": "Row \(index)"]
        )
        return FyreSubtreeNode(
            id: outerID(index),
            kind: .element,
            tagName: "TableRow",
            attributes: ["id": isTwin ? "twin" : "row-\(index)"],
            children: [cell]
        )
    }

    private func document() -> FyreSubtreeNode {
        let rows = (0..<rowCount).map(row)
        let body: FyreSubtreeNode
        switch collection {
        case .list, .styledRows:
            body = FyreSubtreeNode(id: collectionID, kind: .element, tagName: "List", children: rows)
        case .reorderable:
            body = FyreSubtreeNode(
                id: collectionID,
                kind: .element,
                tagName: "List",
                attributes: ["style": "reorderable().reorderContainer(move: move)"],
                children: rows
            )
        case .rowsAndSection, .movableRowsAndSection:
            let section = FyreSubtreeNode(id: 2, kind: .element, tagName: "Section", children: [row(-1)])
            body = FyreSubtreeNode(
                id: collectionID,
                kind: .element,
                tagName: "List",
                attributes: collection == .movableRowsAndSection ? ["style": "onMove(perform: move)"] : [:],
                children: [section] + rows
            )
        case .section, .group, .webForm:
            let tagName = switch collection {
            case .section: "Section"
            case .group: "Group"
            default: "WebForm"
            }
            let holder = FyreSubtreeNode(id: collectionID, kind: .element, tagName: tagName, children: rows)
            body = FyreSubtreeNode(id: 2, kind: .element, tagName: "List", children: [holder])
        case .table:
            let column = FyreSubtreeNode(id: 4, kind: .element, tagName: "TableColumn", attributes: ["title": "Name"])
            body = FyreSubtreeNode(
                id: collectionID,
                kind: .element,
                tagName: "Table",
                attributes: ["selectionMode": "single"],
                children: [column] + rows
            )
        case .lazyVStack:
            let stack = FyreSubtreeNode(id: collectionID, kind: .element, tagName: "LazyVStack", children: rows)
            body = FyreSubtreeNode(id: 2, kind: .element, tagName: "ScrollView", children: [stack])
        }
        return FyreSubtreeNode(id: 1, kind: .document, children: [body])
    }
}
#endif
