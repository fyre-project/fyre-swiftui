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
/// during view evaluation. Row selection synchronizes via `session.editControl(node.id, state: .selection(values:))`.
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
                .modifier(FyreScrollContainer(node: node))
        }
    }
}

private typealias FyreTableColumn = SwiftUI.TableColumn<FyreTableRowItem, Never, FyreTableCellView, SwiftUI.Text>

/// Making a `SelectableTable` reads the selection. `Table` must not do that, or it builds all rows again when the
/// selection changes.
private struct TableContent: View {
    let node: FyreNode
    let rows: [FyreTableRowItem]
    let columns: [FyreTableColumn]

    var body: some View {
        SelectableTable(node: node, rows: rows, columns: columns)
    }
}

private struct SelectableTable: View {
    let node: FyreNode
    let rows: [FyreTableRowItem]
    let columns: [FyreTableColumn]

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var localSingleSelection: String?
    @State private var localMultiSelection: Set<String>
    @State private var hasLocalOverride: Bool = false
    @State private var latchedMultiSelect: Bool

    init(node: FyreNode, rows: [FyreTableRowItem], columns: [FyreTableColumn]) {
        self.node = node
        self.rows = rows
        self.columns = columns
        let initialValues = List.authoritativeValues(for: node, session: nil)
        self._localSingleSelection = State(initialValue: initialValues?.first)
        self._localMultiSelection = State(initialValue: Set(initialValues ?? []))
        self._latchedMultiSelect = State(initialValue: List.initialMultiSelectLatch(for: node))
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var usesSelection: Bool { List.usesSelection(node) }

    private var allowsMultipleSelection: Bool {
        List.resolvedAllowsMultipleSelection(for: node, latchedMultiSelect: latchedMultiSelect)
    }

    private var authoritativeValues: [String]? {
        List.authoritativeValues(for: node, session: activeSession)
    }

    private var currentSingleSelection: String? {
        List.resolveSingleSelection(
            authoritativeValues: authoritativeValues,
            localSelection: localSingleSelection,
            hasLocalOverride: hasLocalOverride,
            isAttached: activeSession != nil
        )
    }

    private var currentMultiSelection: Set<String> {
        List.resolveMultiSelection(
            authoritativeValues: authoritativeValues,
            localSelection: localMultiSelection,
            hasLocalOverride: hasLocalOverride,
            isAttached: activeSession != nil
        )
    }

    private var singleSelectionBinding: Binding<String?> {
        Binding(
            get: { currentSingleSelection },
            set: { newValue in
                guard !node.isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                let current = currentSingleSelection
                guard newValue != current else { return }
                localSingleSelection = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: newValue.map { [$0] } ?? []),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    private var multiSelectionBinding: Binding<Set<String>> {
        Binding(
            get: { currentMultiSelection },
            set: { newValue in
                guard !node.isDisabled, !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                let current = currentMultiSelection
                guard newValue != current else { return }
                localMultiSelection = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: newValue.sorted()),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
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
        .onChange(of: node.id) { _, _ in
            hasLocalOverride = false
            let values = List.authoritativeValues(for: node, session: activeSession)
            localSingleSelection = values?.first
            localMultiSelection = Set(values ?? [])
            latchedMultiSelect = List.initialMultiSelectLatch(for: node)
        }
        .onChange(of: authoritativeValues) { _, newValue in
            hasLocalOverride = false
            localSingleSelection = newValue?.first
            localMultiSelection = Set(newValue ?? [])
            if List.explicitMultipleSelectionPreference(for: node) == nil,
               let newValue,
               newValue.count > 1,
               !latchedMultiSelect
            {
                latchedMultiSelect = true
            }
        }
    }

    private var tableRows: some TableRowContent<FyreTableRowItem> {
        ForEach(rows) { row in
            SwiftUI.TableRow(row).selectionDisabled(row.node.isDisabled)
        }
    }

    /// Takes any number of columns, which columns that are named one by one do not.
    private var tableColumns: some TableColumnContent<FyreTableRowItem, Never> {
        TableColumnForEach(columns.indices, id: \.self) { columns[$0] }
    }

    private var plainTable: some View {
        SwiftUI.Table(of: FyreTableRowItem.self) { tableColumns } rows: { tableRows }
    }

    private var singleSelectTable: some View {
        SwiftUI.Table(of: FyreTableRowItem.self, selection: singleSelectionBinding) { tableColumns } rows: { tableRows }
    }

    private var multiSelectTable: some View {
        SwiftUI.Table(of: FyreTableRowItem.self, selection: multiSelectionBinding) { tableColumns } rows: { tableRows }
    }
}

extension Table {
    private func buildColumns(rowCount: Int) -> [FyreTableColumn] {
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

            return column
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

    @MainActor
    static func rowID(for rowNode: FyreNode) -> String {
        let explicitID = rowNode.explicitID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return explicitID.isEmpty ? String(rowNode.viewID) : explicitID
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
                    message: "Duplicate <TableRow> id=\"\(baseID)\" detected — disambiguated as \"\(uniqueID)\".",
                    hint: "Ensure every <TableRow> in a <Table> has a unique non-empty 'id' attribute.",
                    node: child,
                    session: session,
                    dedupeKey: "table-dup-row:\(tableNode.id):\(child.id):\(baseID)",
                    deferSessionRecord: true
                )
            }
            let cells = child.children.filter { $0.templateName == nil && $0.isRenderableInContainer }
            items.append(FyreTableRowItem(id: uniqueID, node: child, cells: cells))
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
            } else if child.tagName == "Group" {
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

    /// Whether this is the first cell of the row that is not hidden.
    private var isFirst: Bool {
        columnIndex == shownColumns.first { cells.indices.contains($0) && !cells[$0].isHidden }
    }
    #endif

    var body: some View {
        // On a Mac, SwiftUI takes the environment away from cells that no row needs, and draws them once more.
        if fyreContext.node != nil, cells.indices.contains(columnIndex) {
            NodeView(node: cells[columnIndex])
                .modifier(FyreAccessibilityBridgeModifier(
                    node: row,
                    isFrozenSnapshot: isFrozenSnapshot,
                    isStructuralContainer: true,
                    isFirstPart: columnIndex == 0
                ))
                #if os(macOS)
                .background {
                    if isFirst, let tableScroll {
                        FyreTableScrollFinder(tableScroll: tableScroll, row: row)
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
