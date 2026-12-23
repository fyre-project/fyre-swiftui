import FyreBridge
import SwiftUI

/// A `<List>`, a `<Form>`, a lazy stack or a lazy grid, for the views that are its direct children.
struct FyreRowContainer: Equatable {
    /// The direction in which a lazy stack or grid grows.
    var axis = Axis.vertical
    /// Whether this is a `<List>`.
    var isList = false
    /// Whether this is a `<List>` with a selection. Each of its rows needs a tag.
    var isSelectable = false
    /// Whether this is a `<Form>`. It gives a control its place only if the control is not inside a stack.
    var isForm = false
    /// The `<Group>` and `<Section>` elements around the rows. What their style says about rows is for each row.
    var groups: [FyreNode] = []

    static func == (a: Self, b: Self) -> Bool {
        a.axis == b.axis && a.isList == b.isList && a.isSelectable == b.isSelectable && a.isForm == b.isForm
            && a.groups.elementsEqual(b.groups, by: ===)
    }
}

extension EnvironmentValues {
    /// Set for a `<Section>` or `<Group>` that is a direct child of the container, because its children are rows too.
    @Entry var fyreRowContainer: FyreRowContainer?
}

/// The children of a `<List>`, `<Form>`, `<Section>`, `<Group>`, lazy stack or lazy grid.
///
/// A container builds only the rows near the screen, because the type of a row says that it is one view.
///
/// All children share one `ForEach`. A row that moves to another one is a new row for SwiftUI, and loses what people type
/// in it. So a `<Section>` that comes in front of a row must not change its `ForEach`.
struct FyreRows: View {
    private let parent: FyreNode
    private let items: [FyreNode.DisambiguatedChildNode]
    private let container: FyreRowContainer?
    private let isEditable: Bool

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreDynamicListActions) private var actions

    /// Without `isEditable`, what people can do with the rows is up to the view around them.
    init(
        parent: FyreNode,
        items: [FyreNode.DisambiguatedChildNode]? = nil,
        container: FyreRowContainer?,
        isEditable: Bool = true
    ) {
        self.parent = parent
        self.items = items ?? parent.disambiguatedRenderableNonTemplateChildren()
        self.container = container
        self.isEditable = isEditable
    }

    private func isOneView(_ child: FyreNode) -> Bool {
        guard child.kind == .element else { return NodeView.isMeasured(child) }
        let registry = (session ?? fyreContext.session)?.engine.registry ?? fyreContext.engine?.registry
        return NodeView.isMeasured(child) && registry?.isOneView(child.tagName) == true
    }

    var body: some View {
        if reorderable != nil, let container, !container.isForm, items.allSatisfy({ isOneView($0.node) }) {
            editable(ForEach(items) { reorderableRow($0, in: container) })
        } else if isSplit {
            ForEach(runs) { run in
                let children = Array(items[run.range])
                if case .rows = run.id, let container {
                    editable(ForEach(children) { row($0, in: container) }, firstIndex: run.range.lowerBound)
                } else {
                    editable(ForEach(children) { openRows($0) }, firstIndex: run.range.lowerBound)
                }
            }
        } else {
            editable(ForEach(items) { child in
                if let container, !container.isForm, isOneView(child.node) {
                    row(child, in: container)
                } else {
                    openRows(child)
                }
            })
        }
    }

    /// A child that is one row.
    @ViewBuilder
    private func row(_ child: FyreNode.DisambiguatedChildNode, in container: FyreRowContainer) -> some View {
        let row = tagged(child.node, styledRow(child.node, in: container))
        // `NodeView` sets the id too, but there a `ScrollViewReader` only finds it once the row has been built.
        if case .element(_, let explicitID, _) = child.id {
            row.id(explicitID)
        } else {
            row
        }
    }

    /// A child that is one row, for a container that has nothing else in it and lets people drag its rows.
    ///
    /// On macOS 27.0, a drag only offers the row as an item if the type of the row says that it is one view. An `if`
    /// around the row spoils that. So every row has a tag and an id here, also where nothing asks for them.
    private func reorderableRow(_ child: FyreNode.DisambiguatedChildNode, in container: FyreRowContainer) -> some View {
        let id = if case .element(_, let explicitID, _) = child.id { explicitID } else { child.renderID }
        return styledRow(child.node, in: container).tag(List.rowTag(for: child.node)).id(id)
    }

    private func styledRow(_ child: FyreNode, in container: FyreRowContainer) -> some View {
        FyreRow(node: child, axis: container.axis).modifier(FyreRowStyle(row: child, groups: container.groups))
    }

    /// A child that can be any number of rows.
    @ViewBuilder
    private func openRows(_ child: FyreNode.DisambiguatedChildNode) -> some View {
        if isEditable {
            // In a `<Group>`, SwiftUI counts from the start of the group. The page needs the index of the group.
            ForEach([child]) { openRow($0.node) }
                .onDelete(perform: deleteAction.map { action in
                    { _ in
                        guard let index = items.firstIndex(where: { $0.id == child.id }) else { return }
                        dispatch(action.eventName, detail: ["indices": [positionInPage(of: index)]])
                    }
                })
        } else {
            openRow(child.node)
        }
    }

    @ViewBuilder
    private func openRow(_ child: FyreNode) -> some View {
        let holdsRows = child.kind == .element && (child.tagName == "Section" || child.tagName == "Group")
        var childContainer = holdsRows ? container : nil
        let _ = childContainer?.groups.append(child)
        let row = NodeView(node: child)
            .environment(\.fyreRowContainer, childContainer)
            .environment(\.fyreDynamicListActions, FyreDynamicListActions())
        if holdsRows {
            row
        } else if container?.isForm == true, NodeView.isMeasured(child) {
            row.background { Color.clear.id(FyreFormRowID(nodeID: child.id)) }
        } else {
            tagged(child, row)
        }
    }

    /// A row with the tag that the selection of a `<List>` finds it by.
    @ViewBuilder
    private func tagged(_ child: FyreNode, _ row: some View) -> some View {
        if container?.isSelectable == true {
            row.tag(List.rowTag(for: child))
        } else {
            row
        }
    }

    // MARK: - Long lists

    /// With more children than this, a `<List>` is long.
    private static let longList = 500

    /// Whether neighbours that are one view each share a `ForEach` of their own, as in a long `<List>`.
    ///
    /// To find a row, a `<List>` goes through the whole `ForEach` if one of its children can be more than one view. With
    /// thousands of rows that takes seconds. But people can only move rows inside one `ForEach`.
    private var isSplit: Bool {
        guard container?.isList == true, items.count > Self.longList else { return false }
        let canMove = actions.onMove?.ownerNodeID == parent.id || actions.reorderable?.ownerNodeID == parent.id
        return !canMove || items.allSatisfy { isOneView($0.node) }
    }

    /// Neighbours that share a `ForEach`.
    private struct Run: Identifiable {
        enum ID: Hashable {
            /// Children that are one view each. The number counts these runs, so that they keep their state when a
            /// `<Section>` comes or goes in front of them.
            case rows(Int)
            /// A child that can be any number of views.
            case child(FyreRenderID)
        }

        let id: ID
        let range: Range<Int>
    }

    private var runs: [Run] {
        var runs: [Run] = []
        var rowRuns = 0
        var start = 0
        while start < items.count {
            let end = items[start...].firstIndex { !isOneView($0.node) } ?? items.count
            if start < end {
                runs.append(Run(id: .rows(rowRuns), range: start..<end))
                rowRuns += 1
            }
            if end < items.count {
                runs.append(Run(id: .child(items[end].id), range: end..<end + 1))
            }
            start = end + 1
        }
        return runs
    }

    // MARK: - Deleting, moving and inserting

    private var canEdit: Bool {
        !parent.isDisabled && !isFrozenSnapshot && !fyreContext.isFrozenSnapshot
    }

    private var deleteAction: FyreDynamicListActions.DeleteAction? {
        actions.onDelete.flatMap { $0.ownerNodeID == parent.id && canEdit ? $0 : nil }
    }

    private var moveAction: FyreDynamicListActions.MoveAction? {
        actions.onMove.flatMap { $0.ownerNodeID == parent.id && canEdit ? $0 : nil }
    }

    private var reorderable: FyreDynamicListActions.ReorderableCollection? {
        actions.reorderable.flatMap { $0.ownerNodeID == parent.id && canEdit ? $0 : nil }
    }

    private var insertAction: FyreDynamicListActions.InsertAction? {
        actions.onInsert.flatMap { $0.ownerNodeID == parent.id && canEdit && !$0.contentTypes.isEmpty ? $0 : nil }
    }

    /// Lets people delete, move and insert `rows`, which are the children from `firstIndex` on.
    @ViewBuilder
    private func editable(_ rows: some DynamicViewContent, firstIndex: Int = 0) -> some View {
        #if !os(tvOS)
        if isEditable, let reorderable, #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            listActions(rows.reorderable(collectionID: reorderable.collectionID ?? ""), firstIndex: firstIndex)
        } else {
            listActions(rows, firstIndex: firstIndex)
        }
        #else
        listActions(rows, firstIndex: firstIndex)
        #endif
    }

    @ViewBuilder
    private func listActions(_ rows: some DynamicViewContent, firstIndex: Int) -> some View {
        let editableRows = rows
            .onDelete(perform: deleteAction.map { action in
                { offsets in
                    let indices = offsets.map { positionInPage(of: firstIndex + $0) }
                    dispatch(action.eventName, detail: ["indices": indices])
                }
            })
            .onMove(perform: moveAction.map { action in
                { source, destination in
                    dispatch(action.eventName, detail: [
                        "fromOffsets": source.map(positionInPage), "toOffset": positionInPage(of: destination),
                    ])
                }
            })
        if !isEditable {
            rows
        } else if let insertAction {
            editableRows.onInsert(of: insertAction.contentTypes) { index, providers in
                guard canEdit, let session = session ?? fyreContext.session else { return }
                FyreTransferElement(node: parent, session: session).receive(
                    providers.map { [$0] },
                    as: insertAction.eventName,
                    adding: FyreTransferDetail(index: positionInPage(of: firstIndex + index))
                )
            }
        } else {
            editableRows
        }
    }

    /// The place of a row for the page, which also counts the hidden ones.
    private func positionInPage(of index: Int) -> Int {
        let siblings = parent.children
        let end = items.indices.contains(index) ? siblings.firstIndex { $0 === items[index].node } : nil
        return index + siblings[..<(end ?? siblings.endIndex)].count {
            $0.isHidden && ($0.templateName == nil || (parent.tagName == "Section" && $0.templateName == "content"))
        }
    }

    private func dispatch(_ eventName: String, detail: [String: Any]) {
        guard canEdit else { return }
        FyreControlHelpers.dispatchCustomEvent(
            parent,
            name: eventName,
            detail: detail,
            isFromUser: true,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }
}

/// A row whose type says that it is one view.
private struct FyreRow: View {
    let node: FyreNode
    let axis: Axis

    var body: some View {
        // The stack is the one view. SwiftUI looks inside when the row is near the screen.
        let stack = axis == .horizontal ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
        stack {
            NodeView(node: node)
                .environment(\.fyreRowContainer, nil)
                .environment(\.fyreDynamicListActions, FyreDynamicListActions())
        }
    }
}
