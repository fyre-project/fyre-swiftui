//
//  Table.swift
//  FyreSwiftUI
//

import Foundation
import FyreBridge
import SwiftUI

#if !os(tvOS) && !os(watchOS)

/// A container organized by rows (`<TableRow>`) and columns (`<TableColumn>`).
///
/// Row and column definitions are derived purely from `node.children` with no state mutation
/// during view evaluation.
struct Table: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    var body: some View {
        let rows = Self.buildRows(from: node, session: activeSession)
        let columns = buildColumns(rowCount: rows.count)
        if !columns.isEmpty {
            TableContent(node: node, rows: rows, columns: columns)
                .scrollContainer(for: node)
        }
    }
}

private typealias FyreTableColumn = SwiftUI.TableColumn<FyreTableRowItem, Never, FyreTableCellView, SwiftUI.Text>

/// A column, and what the style of its `<TableColumn>` says about the column itself.
private struct FyreTableColumnItem {
    let column: FyreTableColumn
    let modifiers: [any FyreElementModifier]
}

extension TableColumnContent<FyreTableRowItem, Never> {
    fileprivate func fyreModifiers(
        _ modifiers: [any FyreElementModifier]
    ) -> some TableColumnContent<FyreTableRowItem, Never> {
        fyreAlignment(modifiers).fyreDefaultVisibility(modifiers).fyreDisabledBehavior(modifiers)
            .fyreCustomizationID(modifiers)
    }

    @TableColumnBuilder<FyreTableRowItem, Never>
    private func fyreAlignment(
        _ modifiers: [any FyreElementModifier]
    ) -> some TableColumnContent<FyreTableRowItem, Never> {
        if case .alignment(let alignment)? = modifiers.last(AlignmentModifier.self) {
            self.alignment(alignment)
        } else {
            self
        }
    }

    @TableColumnBuilder<FyreTableRowItem, Never>
    private func fyreDefaultVisibility(
        _ modifiers: [any FyreElementModifier]
    ) -> some TableColumnContent<FyreTableRowItem, Never> {
        if case .defaultVisibility(let visibility)? = modifiers.last(DefaultVisibilityModifier.self) {
            defaultVisibility(visibility)
        } else {
            self
        }
    }

    @TableColumnBuilder<FyreTableRowItem, Never>
    private func fyreDisabledBehavior(
        _ modifiers: [any FyreElementModifier]
    ) -> some TableColumnContent<FyreTableRowItem, Never> {
        if case .disabledCustomizationBehavior(let behavior)? =
            modifiers.last(DisabledCustomizationBehaviorModifier.self)
        {
            disabledCustomizationBehavior(behavior)
        } else {
            self
        }
    }

    @TableColumnBuilder<FyreTableRowItem, Never>
    private func fyreCustomizationID(
        _ modifiers: [any FyreElementModifier]
    ) -> some TableColumnContent<FyreTableRowItem, Never> {
        if case .customizationID(let id)? = modifiers.last(CustomizationIDModifier.self) {
            customizationID(id)
        } else {
            self
        }
    }
}

/// Making a `SelectableTable` reads the selection. `Table` must not do that, or it builds all rows again when the
/// selection changes.
private struct TableContent: View {
    let node: FyreNode
    let rows: [FyreTableRowItem]
    let columns: [FyreTableColumnItem]

    var body: some View {
        SelectableTable(node: node, rows: rows, columns: columns)
    }
}

private struct SelectableTable: View {
    let node: FyreNode
    let rows: [FyreTableRowItem]
    let columns: [FyreTableColumnItem]

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNamespace) private var fyreNamespace

    @State private var latchedMultiSelect: Bool
    /// How the user has arranged the columns, until the page asks for something else.
    @State private var arrangedColumns: TableColumnCustomization<FyreTableRowItem>?

    init(node: FyreNode, rows: [FyreTableRowItem], columns: [FyreTableColumnItem]) {
        self.node = node
        self.rows = rows
        self.columns = columns
        self._latchedMultiSelect = State(initialValue: List.initialMultiSelectLatch(for: node))
    }

    private var usesSelection: Bool { List.usesSelection(node) }

    private var allowsMultipleSelection: Bool {
        List.resolvedAllowsMultipleSelection(for: node, latchedMultiSelect: latchedMultiSelect)
    }

    private var singleSelection: Binding<String?> {
        Binding(get: { node.selectedValues.first }, set: { select($0.map { [$0] } ?? []) })
    }

    private var multiSelection: Binding<Set<String>> {
        Binding(get: { Set(node.selectedValues) }, set: { select($0) })
    }

    private var requestedColumns: TableColumnCustomization<FyreTableRowItem>? {
        node.attributeValue(for: "columnCustomization").flatMap(TableColumnCustomization<FyreTableRowItem>.init(json:))
    }

    /// Only a `<Table>` with `columnCustomization` lets the user arrange its columns.
    private var columnCustomization: Binding<TableColumnCustomization<FyreTableRowItem>>? {
        guard node.attributes["columnCustomization"] != nil else { return nil }
        return Binding(
            get: { arrangedColumns ?? requestedColumns ?? TableColumnCustomization() }, set: { arrangedColumns = $0 }
        )
    }

    /// Tells the page how the columns are arranged, so that it can bring this back the next time. SwiftUI also writes the
    /// widths by itself, as to the binding of an app.
    private func report(_ arranged: TableColumnCustomization<FyreTableRowItem>) {
        guard let session = session ?? fyreContext.session,
              !session.drops("change", of: node, if: isFrozenSnapshot || fyreContext.isFrozenSnapshot) else { return }
        let json = arranged.json
        // Two texts of one arrangement can differ, so this compares the values.
        NodeAttributeReference<String>(attributeName: "columnCustomization").report(
            json, insteadOf: arranged == requestedColumns ? json : nil, to: node, in: session, isFromUser: false
        )
    }

    private func select(_ ids: Set<String>) {
        FyreControlHelpers.select(
            rows.filter { ids.contains($0.id) }.compactMap(\.node.rowValue),
            in: node,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    var body: some View {
        SwiftUI.Group {
            if usesSelection {
                if allowsMultipleSelection {
                    multiSelectTable
                } else {
                    singleSelectTable
                }
            } else {
                plainTable
            }
        }
        .onEveryChange(of: node.id) { _, _ in
            latchedMultiSelect = List.initialMultiSelectLatch(for: node)
        }
        .onEveryChange(of: node.selectedValues.count > 1) { _, isSeveral in
            if isSeveral { latchedMultiSelect = true }
        }
        .onEveryChange(of: node.instanceID) {
            // What the user has arranged stays if the page does not say what it wants.
            if requestedColumns != nil { arrangedColumns = nil }
        }
        .onEveryChange(of: node.attributeValue(for: "columnCustomization")) { arrangedColumns = nil }
        .onEveryChange(of: arrangedColumns) { _, arranged in
            if let arranged { report(arranged) }
        }
    }

    private var tableRows: some TableRowContent<FyreTableRowItem> {
        let table = (session ?? fyreContext.session).map {
            FyreTableRowContext(
                session: $0, namespace: fyreNamespace ?? fyreContext.namespace,
                isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
            )
        }
        return ForEach(rows) { row in
            SwiftUI.TableRow(row)
                .selectionDisabled(row.node.isDisabled || row.node.rowValue == nil)
                .fyreModifiers(of: row, in: table)
        }
    }

    /// Takes any number of columns, which columns that are named one by one do not.
    private var tableColumns: some TableColumnContent<FyreTableRowItem, Never> {
        TableColumnForEach(columns.indices, id: \.self) { columns[$0].column.fyreModifiers(columns[$0].modifiers) }
    }

    @ViewBuilder
    private var plainTable: some View {
        if let columnCustomization {
            SwiftUI.Table(of: FyreTableRowItem.self, columnCustomization: columnCustomization) { tableColumns } rows: {
                tableRows
            }
        } else {
            SwiftUI.Table(of: FyreTableRowItem.self) { tableColumns } rows: { tableRows }
        }
    }

    @ViewBuilder
    private var singleSelectTable: some View {
        if let columnCustomization {
            SwiftUI.Table(
                of: FyreTableRowItem.self, selection: singleSelection, columnCustomization: columnCustomization
            ) { tableColumns } rows: { tableRows }
        } else {
            SwiftUI.Table(of: FyreTableRowItem.self, selection: singleSelection) { tableColumns } rows: { tableRows }
        }
    }

    @ViewBuilder
    private var multiSelectTable: some View {
        if let columnCustomization {
            SwiftUI.Table(
                of: FyreTableRowItem.self, selection: multiSelection, columnCustomization: columnCustomization
            ) { tableColumns } rows: { tableRows }
        } else {
            SwiftUI.Table(of: FyreTableRowItem.self, selection: multiSelection) { tableColumns } rows: { tableRows }
        }
    }
}

extension Table {
    private func buildColumns(rowCount: Int) -> [FyreTableColumnItem] {
        let columnNodes = Self.resolveColumnNodes(in: node)

        if columnNodes.isEmpty && rowCount > 0 {
            FyreDiagnostics.emit(
                code: .view002,
                message: "<Table> has \(rowCount) <TableRow> element(s) but zero <TableColumn> definitions — table content cannot render.",
                hint: "Add at least one <TableColumn title=\"...\" /> child to <Table>.",
                node: node,
                session: activeSession,
                dedupeKey: "table-no-cols:\(node.id)",
                deferSessionRecord: true
            )
        }

        // The cells of a hidden column are hidden with it, so the others keep their number.
        let shownColumns = columnNodes.indices.filter { !columnNodes[$0].isInHiddenElement }
        return shownColumns.map { index in
            let columnNode = columnNodes[index]
            let label = columnNode.attributeValue(for: "title")?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? TextView.normalizeTextSegment(columnNode.textContent)
            var column = SwiftUI.TableColumn(label) { (row: FyreTableRowItem) in
                FyreTableCellView(row: row.node, cells: row.cells, shownColumns: shownColumns, columnIndex: index)
            }

            if let fixedWidth = FyreNumberParsing.parseNonNegativeCGFloat(columnNode.attributeValue(for: "width")) {
                column = column.width(fixedWidth)
            } else {
                var minWidth = FyreNumberParsing.parseNonNegativeCGFloat(columnNode.attributeValue(for: "minWidth"))
                var idealWidth = FyreNumberParsing.parseNonNegativeCGFloat(columnNode.attributeValue(for: "idealWidth"))
                var maxWidth = FyreNumberParsing.parseNonNegativeCGFloat(columnNode.attributeValue(for: "maxWidth"))
                if let lo = minWidth, let hi = maxWidth, lo > hi {
                    minWidth = hi
                    maxWidth = lo
                }
                if let ideal = idealWidth {
                    var clampedIdeal = ideal
                    if let lo = minWidth {
                        clampedIdeal = max(clampedIdeal, lo)
                    }
                    if let hi = maxWidth {
                        clampedIdeal = min(clampedIdeal, hi)
                    }
                    idealWidth = clampedIdeal
                }
                if minWidth != nil || idealWidth != nil || maxWidth != nil {
                    column = column.width(min: minWidth, ideal: idealWidth, max: maxWidth)
                }
            }

            return FyreTableColumnItem(column: column, modifiers: columnNode.elementModifiers(session: activeSession))
        }
    }

    // MARK: - Row & Column Extraction

    @MainActor
    static func resolveRowNodes(in tableNode: FyreNode) -> [FyreNode] {
        elements(named: "TableRow", template: "rows", in: tableNode, children: \.shownChildren)
    }

    /// All columns, also the hidden ones, because a cell belongs to the column with the same number.
    @MainActor
    static func resolveColumnNodes(in tableNode: FyreNode) -> [FyreNode] {
        elements(named: "TableColumn", template: "columns", in: tableNode, children: \.children)
    }

    /// The selection of a `Table` has the ids of its rows. A row without a name gets one that no page can write.
    @MainActor
    static func rowID(for rowNode: FyreNode) -> String {
        rowNode.rowValue ?? "\0\(rowNode.viewID)"
    }

    @MainActor
    static func buildRows(from tableNode: FyreNode, session: FyreTabSession? = nil) -> [FyreTableRowItem] {
        let rowNodes = resolveRowNodes(in: tableNode)
        var seenIDs: Set<String> = []
        var items: [FyreTableRowItem] = []
        items.reserveCapacity(rowNodes.count)

        for child in rowNodes {
            let baseID = rowID(for: child)
            let uniqueID: String
            if seenIDs.insert(baseID).inserted {
                uniqueID = baseID
            } else {
                var candidate = "\(baseID)#\(child.viewID)"
                var salt = 2
                while !seenIDs.insert(candidate).inserted {
                    candidate = "\(baseID)#\(child.viewID)-\(salt)"
                    salt += 1
                }
                uniqueID = candidate
                FyreDiagnostics.emit(
                    code: .attr001,
                    message: "Two <TableRow> elements have the same name \"\(baseID)\". Selecting one selects the first of them.",
                    hint: "Give every <TableRow> in a <Table> another 'tag' or 'id'.",
                    node: child,
                    session: session,
                    dedupeKey: "table-dup-row:\(tableNode.id):\(child.id):\(baseID)",
                    deferSessionRecord: true
                )
            }
            let cells = child.children.filter { $0.templateName == nil && $0.isRenderableInContainer }
            let modifiers = child.elementModifiers(session: session)
            items.append(FyreTableRowItem(id: uniqueID, node: child, cells: cells, modifiers: modifiers))
        }
        return items
    }

    @MainActor
    private static func elements(
        named tagName: String,
        template: String,
        in tableNode: FyreNode,
        children: (FyreNode) -> [FyreNode]
    ) -> [FyreNode] {
        let templateContainers = children(tableNode).filter { $0.templateName == template }
        guard !templateContainers.isEmpty else {
            return elements(named: tagName, from: children(tableNode).filter { $0.templateName == nil }, children: children)
        }
        return templateContainers.filter { $0.kind == .element }.flatMap {
            $0.tagName == tagName ? [$0] : elements(named: tagName, from: children($0), children: children)
        }
    }

    @MainActor
    private static func elements(
        named tagName: String,
        from nodes: [FyreNode],
        children: (FyreNode) -> [FyreNode]
    ) -> [FyreNode] {
        var result: [FyreNode] = []
        var stack: [FyreNode] = nodes.reversed()
        while let child = stack.popLast() {
            guard child.kind == .element else { continue }
            if child.tagName == tagName {
                result.append(child)
            } else if child.isGroup {
                stack.append(contentsOf: children(child).filter { $0.templateName == nil }.reversed())
            }
        }
        return result
    }
}

struct FyreTableRowItem: Identifiable {
    let id: String
    let node: FyreNode
    let cells: [FyreNode]
    /// What the style of the row says about it.
    let modifiers: [any FyreElementModifier]
}

extension TableColumnCustomization<FyreTableRowItem> {
    /// The text of `columnCustomization`: the JSON that SwiftUI writes for a customization.
    init?(json: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { return nil }
        self = value
    }

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

private struct FyreTableCellView: View {
    let row: FyreNode
    let cells: [FyreNode]
    let shownColumns: [Int]
    let columnIndex: Int
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    #if os(macOS)
    @Environment(\.fyreTableScroll) private var tableScroll
    #endif

    /// Whether this is the first cell of the row that is not hidden.
    private var isFirst: Bool {
        columnIndex == shownColumns.first { cells.indices.contains($0) && !cells[$0].isHidden }
    }

    var body: some View {
        // On a Mac, SwiftUI takes the environment away from cells that no row needs, and draws them once more.
        if fyreContext.node != nil, cells.indices.contains(columnIndex) {
            #if os(macOS)
            // It has to be there before the elements in the cell look for it.
            let measuredRow = tableScroll.flatMap { fyreContext.session?.measurement.row(for: row, in: $0) }
            #endif
            NodeView(node: cells[columnIndex])
                .modifier(FyreAccessibilityBridgeModifier(
                    node: row,
                    isFrozenSnapshot: isFrozenSnapshot,
                    isStructuralContainer: true,
                    isFirstPart: isFirst
                ))
                #if os(macOS)
                .background {
                    if isFirst, let tableScroll, let measuredRow {
                        FyreTableScrollFinder(tableScroll: tableScroll, row: measuredRow)
                    }
                }
                #endif
                // It also updates what was in such a cell until then, which still needs the page.
                .environment(\.fyreContext, fyreContext)
        } else {
            EmptyView()
        }
    }
}
#endif
