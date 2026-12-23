import FyreBridge
import SwiftUI

/// A `<List>`, a `<Form>`, a lazy stack or a lazy grid, for the views that are its direct children.
struct FyreRowContainer: Equatable {
    /// The direction in which a lazy stack or grid grows.
    var axis = Axis.vertical
    /// Whether this is a `<List>` with a selection. Each of its rows needs a tag.
    var isSelectable = false
    /// Whether this is a `<Form>`. It gives a control its place only if the control is not inside a stack.
    var isForm = false
    /// The `<Group>` and `<Section>` elements around the rows. What their style says about rows is for each row.
    var groups: [FyreNode] = []

    static func == (a: Self, b: Self) -> Bool {
        a.axis == b.axis && a.isSelectable == b.isSelectable && a.isForm == b.isForm
            && a.groups.elementsEqual(b.groups, by: ===)
    }
}

extension EnvironmentValues {
    /// Set for a `<Section>` or `<Group>` that is a direct child of the container, because its children are rows too.
    @Entry var fyreRowContainer: FyreRowContainer?
}

/// The children of a `<List>`, `<Form>`, `<Section>`, `<Group>`, lazy stack or lazy grid.
///
/// A container builds only the rows near the screen if the type of a row says that it is one view. So neighbours that
/// are one view each share a `ForEach`, and a child that can be more, such as a `<Section>`, gets its own.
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
        if let container, !container.isForm {
            ForEach(runs) { run in
                let children = Array(items[run.range])
                if case .rows = run.id {
                    editable(ForEach(children) { row($0, in: container) }, range: run.range)
                } else {
                    editable(ForEach(children) { openRow($0.node) }, range: run.range)
                }
            }
        } else {
            editable(ForEach(items) { openRow($0.node) }, range: items.indices)
        }
    }

    /// A child that is one row.
    @ViewBuilder
    private func row(_ child: FyreNode.DisambiguatedChildNode, in container: FyreRowContainer) -> some View {
        let row = tagged(
            child.node,
            FyreRow(node: child.node, axis: container.axis)
                .modifier(FyreRowStyle(row: child.node, groups: container.groups))
        )
        // `NodeView` sets the id too, but there a `ScrollViewReader` only finds it once the row has been built.
        if case .element(_, let explicitID, _) = child.id {
            row.id(explicitID)
        } else {
            row
        }
    }

    /// A child that can be any number of rows.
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

    // MARK: - Runs

    /// Neighbours that share a `ForEach`.
    private struct Run: Identifiable {
        enum ID: Hashable {
            /// Children that are one view each. The number counts these runs, so that they keep their state when a
            /// `<Section>` comes or goes in front of them.
            case rows(Int)
            /// A child that can be any number of views.
            case child(FyreRenderID)
            case all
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
        // People can only move rows inside a `ForEach`, and only drop something on an empty list if it has one.
        let canMove = actions.onMove?.ownerNodeID == parent.id || reorderable != nil
        if runs.isEmpty || (runs.count > 1 && canMove) {
            return [Run(id: .all, range: items.indices)]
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

    /// Lets people delete, move and insert `rows`, which are the children in `range`.
    @ViewBuilder
    private func editable(_ rows: some DynamicViewContent, range: Range<Int>) -> some View {
        #if !os(tvOS)
        if isEditable, let reorderable, #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            listActions(rows.reorderable(collectionID: reorderable.collectionID ?? ""), range: range)
        } else {
            listActions(rows, range: range)
        }
        #else
        listActions(rows, range: range)
        #endif
    }

    @ViewBuilder
    private func listActions(_ rows: some DynamicViewContent, range: Range<Int>) -> some View {
        let editableRows = rows
            .onDelete(perform: deleteAction.map { action in
                { offsets in
                    // In a `<Group>`, SwiftUI counts from the start of the group.
                    let indices = offsets.map { positionInPage(of: min(range.lowerBound + $0, range.upperBound - 1)) }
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
                dispatch(
                    insertAction.eventName,
                    detail: ["index": positionInPage(of: range.lowerBound + index), "providerCount": providers.count]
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
