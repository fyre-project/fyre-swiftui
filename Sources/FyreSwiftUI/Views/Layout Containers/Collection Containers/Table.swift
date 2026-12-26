//
//  Table.swift
//  FyreSwiftUI
//

import Foundation
import FyreBridge
import SwiftUI

#if !os(tvOS) && !os(watchOS)

/// A container organized by rows (`<TableRow>`) and columns (`<TableColumn>`). The rows can be in `<Section>`s.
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
        let sections = Self.buildSections(from: node, session: activeSession)
        let columns = buildColumns(rowCount: sections.reduce(0) { $0 + $1.rows.count })
        if !columns.isEmpty {
            TableContent(node: node, sections: sections, columns: columns)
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
        if case .defaultVisibility(let visibility, _)? = modifiers.last(DefaultVisibilityModifier.self) {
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
    let sections: [FyreTableSection]
    let columns: [FyreTableColumnItem]

    var body: some View {
        SelectableTable(node: node, sections: sections, columns: columns)
    }
}

private struct SelectableTable: View {
    let node: FyreNode
    let sections: [FyreTableSection]
    let columns: [FyreTableColumnItem]

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNamespace) private var fyreNamespace

    @State private var latchedMultiSelect: Bool
    /// How the user has arranged the columns, until the page asks for something else.
    @State private var arrangedColumns: TableColumnCustomization<FyreTableRowItem>?

    init(node: FyreNode, sections: [FyreTableSection], columns: [FyreTableColumnItem]) {
        self.node = node
        self.sections = sections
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

    private var requestedColumns: TableColumnCustomization<FyreTableRowItem>? { node.arrangement("columnCustomization") }

    private var shownColumns: TableColumnCustomization<FyreTableRowItem> {
        arrangedColumns ?? requestedColumns ?? TableColumnCustomization()
    }

    /// Only a `<Table>` with `columnCustomization` lets the user arrange its columns.
    private var columnCustomization: Binding<TableColumnCustomization<FyreTableRowItem>>? {
        guard node.attributes["columnCustomization"] != nil else { return nil }
        // SwiftUI can write what it has read, which the user has not done.
        return Binding(get: { shownColumns }, set: { if $0 != shownColumns { arrangedColumns = $0 } })
    }

    private func select(_ ids: Set<String>) {
        FyreControlHelpers.select(
            sections.flatMap(\.rows).filter { ids.contains($0.id) }.compactMap(\.node.rowValue),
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
        .modifier(FyreArrangementSync(node: node, attribute: "columnCustomization", arranged: $arrangedColumns))
    }

    private var tableRows: some TableRowContent<FyreTableRowItem> {
        let table = (session ?? fyreContext.session).map {
            FyreElementContext(
                session: $0, namespace: fyreNamespace ?? fyreContext.namespace,
                isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
            )
        }
        return ForEach(sections) { sectionContent(of: $0, in: table) }
    }

    @TableRowBuilder<FyreTableRowItem>
    private func sectionContent(
        of section: FyreTableSection, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        if let element = section.node, element.attributes["isExpanded"] != nil {
            SwiftUI.Section(isExpanded: isExpanded(element)) {
                rowContent(section.rows, in: table, isDisabled: element.isDisabled)
            } header: {
                FyreTableHeaderView(section: element)
            }
        } else if let element = section.node, element.hasTemplate("header") {
            SwiftUI.Section {
                rowContent(section.rows, in: table, isDisabled: element.isDisabled)
            } header: {
                FyreTableHeaderView(section: element)
            }
        } else if let element = section.node {
            SwiftUI.Section {
                rowContent(section.rows, in: table, isDisabled: element.isDisabled)
            }
        } else {
            rowContent(section.rows, in: table, isDisabled: false)
        }
    }

    private func rowContent(
        _ rows: [FyreTableRowItem], in table: FyreElementContext?, isDisabled: Bool
    ) -> some TableRowContent<FyreTableRowItem> {
        ForEach(rows) { row in
            SwiftUI.TableRow(row)
                .selectionDisabled(isDisabled || row.node.isDisabled || row.node.rowValue == nil)
                .fyreModifiers(of: row, in: table)
        }
    }

    private func isExpanded(_ section: FyreNode) -> Binding<Bool> {
        Binding(
            get: { section.controlState != .checked(false) },
            set: { isExpanded in
                guard isExpanded != (section.controlState != .checked(false)) else { return }
                FyreControlHelpers.editControl(
                    section,
                    state: .checked(isExpanded),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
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
        resolveSections(in: tableNode).flatMap(\.rows)
    }

    /// The `<TableRow>`s in their `<Section>`s. Rows that come one after the other outside of one are together.
    @MainActor
    private static func resolveSections(in tableNode: FyreNode) -> [(node: FyreNode?, rows: [FyreNode])] {
        var sections: [(node: FyreNode?, rows: [FyreNode])] = []
        let found = elements(named: ["TableRow", "Section"], template: "rows", in: tableNode, children: \.shownChildren)
        for element in found {
            if element.tagName == "Section" {
                let content = element.childNodes(in: "content", default: true)
                sections.append((element, elements(named: ["TableRow"], from: content, children: \.shownChildren)))
            } else if let last = sections.last, last.node == nil {
                sections[sections.count - 1].rows.append(element)
            } else {
                sections.append((nil, [element]))
            }
        }
        return sections
    }

    /// All columns, also the hidden ones, because a cell belongs to the column with the same number.
    @MainActor
    static func resolveColumnNodes(in tableNode: FyreNode) -> [FyreNode] {
        elements(named: ["TableColumn"], template: "columns", in: tableNode, children: \.children)
    }

    /// The selection of a `Table` has the ids of its rows. A row without a name gets one that no page can write.
    @MainActor
    static func rowID(for rowNode: FyreNode) -> String {
        rowNode.rowValue ?? "\0\(rowNode.viewID)"
    }

    @MainActor
    static func buildRows(from tableNode: FyreNode, session: FyreTabSession? = nil) -> [FyreTableRowItem] {
        buildSections(from: tableNode, session: session).flatMap(\.rows)
    }

    @MainActor
    static func buildSections(from tableNode: FyreNode, session: FyreTabSession? = nil) -> [FyreTableSection] {
        var seenIDs: Set<String> = []
        var sections: [FyreTableSection] = []
        var previousSection: FyreNodeID?

        for (element, rowNodes) in resolveSections(in: tableNode) {
            if let element, element.hasTemplate("footer") {
                FyreDiagnostics.emit(
                    code: .view002,
                    message: "A <Section> in a <Table> has no footer in SwiftUI.",
                    hint: "Remove the template=\"footer\" child.",
                    node: element,
                    session: session,
                    dedupeKey: "table-section-footer:\(element.id)",
                    deferSessionRecord: true
                )
            }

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

            let id: FyreTableSection.ID = element.map { .section($0.viewID) } ?? .rows(after: previousSection)
            previousSection = element?.viewID ?? previousSection
            sections.append(FyreTableSection(id: id, node: element, rows: items))
        }
        return sections
    }

    @MainActor
    private static func elements(
        named tagNames: Set<String>,
        template: String,
        in tableNode: FyreNode,
        children: (FyreNode) -> [FyreNode]
    ) -> [FyreNode] {
        let templateContainers = children(tableNode).filter { $0.templateName == template }
        guard !templateContainers.isEmpty else {
            return elements(named: tagNames, from: children(tableNode).filter { $0.templateName == nil }, children: children)
        }
        return templateContainers.filter { $0.kind == .element }.flatMap {
            tagNames.contains($0.tagName) ? [$0] : elements(named: tagNames, from: children($0), children: children)
        }
    }

    /// Looks into `<Group>`s, and into a `<Section>` that is not one of the names itself.
    @MainActor
    private static func elements(
        named tagNames: Set<String>,
        from nodes: [FyreNode],
        children: (FyreNode) -> [FyreNode]
    ) -> [FyreNode] {
        var result: [FyreNode] = []
        var stack: [FyreNode] = nodes.reversed()
        while let child = stack.popLast() {
            guard child.kind == .element else { continue }
            if tagNames.contains(child.tagName) {
                result.append(child)
            } else if child.isGroup || child.tagName == "Section" {
                stack.append(contentsOf: children(child).filter { $0.templateName == nil }.reversed())
            }
        }
        return result
    }
}

/// The rows of one `<Section>`, or rows that come one after the other outside of one.
struct FyreTableSection: Identifiable {
    enum ID: Hashable {
        case section(FyreNodeID)
        case rows(after: FyreNodeID?)
    }

    let id: ID
    /// The `<Section>`, or nothing for rows outside one.
    let node: FyreNode?
    let rows: [FyreTableRowItem]
}

struct FyreTableRowItem: Identifiable {
    let id: String
    let node: FyreNode
    let cells: [FyreNode]
    /// What the style of the row says about it.
    let modifiers: [any FyreElementModifier]
}

/// The header of a `<Section>`. Like a cell, it can be there without the environment for a moment.
private struct FyreTableHeaderView: View {
    let section: FyreNode
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        if fyreContext.node != nil {
            section.childrenViews(in: "header")
                .environment(\.fyreContext, fyreContext)
        }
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
