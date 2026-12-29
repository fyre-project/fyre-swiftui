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
    /// Whether this is a `<List>` in which the user follows a link by selecting its row.
    var followsLinks = false
    /// Whether this is a `<Form>`. It gives a control its place only if the control is not inside a stack.
    var isForm = false
    /// The `<Group>`, `<Section>` and `<DisclosureGroup>` elements around the rows. What their style says about rows is for
    /// each row.
    var groups: [FyreNode] = []

    static func == (a: Self, b: Self) -> Bool {
        a.axis == b.axis && a.isList == b.isList && a.isSelectable == b.isSelectable && a.followsLinks == b.followsLinks
            && a.isForm == b.isForm && a.groups.elementsEqual(b.groups, by: ===)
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

    private var registry: FyreElementRegistry? {
        (session ?? fyreContext.session)?.engine.registry ?? fyreContext.engine?.registry
    }

    private func isOneView(_ child: FyreNode) -> Bool {
        guard child.kind == .element else { return NodeContent.isMeasured(child) }
        return NodeContent.isMeasured(child) && registry?.isOneView(child.tagName) == true
    }

    /// Whether the Swift code of an element of the app can have a style for the list.
    private func hasStyleInSwift(_ child: FyreNode, in container: FyreRowContainer) -> Bool {
        container.isList && child.kind == .element && registry?.hasRowStyle(child.tagName) == true
    }

    var body: some View {
        if reorderable != nil, let container, !container.isForm, items.allSatisfy({ isOneView($0.node) }) {
            if container.isList {
                editable(ForEach(items) { typedRow($0.node, in: container, ListDragPicture.self) })
            } else {
                editable(ForEach(items) { typedRow($0.node, in: container, NoDragPicture.self) })
            }
        } else if isSplit, let container {
            // SwiftUI goes through all rows of a `ForEach` that is inside another one. So the first run of rows, which is
            // nearly always the longest, is not inside one.
            let start = items.firstIndex { isOneView($0.node) } ?? items.count
            let end = items[start...].firstIndex { !isOneView($0.node) } ?? items.count
            openRows(at: 0..<start)
            typedRows(at: start..<end, in: container)
            ForEach(runs(from: end)) { run in
                if case .rows = run.id { typedRows(at: run.range, in: container) } else { openRows(at: run.range) }
            }
        } else if container?.isList == true {
            mixedRows(ListDragPicture.self)
        } else {
            mixedRows(NoDragPicture.self)
        }
    }

    private func mixedRows(_ picture: (some FyreDragPicture).Type) -> some View {
        editable(ForEach(items) { child in
            if let container, !container.isForm, isOneView(child.node), !hasStyleInSwift(child.node, in: container) {
                row(child, in: container, picture)
            } else {
                openRows(child)
            }
        })
    }

    /// A child that is one row.
    @ViewBuilder
    private func row<Picture: FyreDragPicture>(
        _ child: FyreNode.DisambiguatedChildNode, in container: FyreRowContainer, _: Picture.Type
    ) -> some View {
        let style = FyreRowStyle<Picture>(row: child.node, container: container)
        let row = tagged(child.node, FyreRow(node: child.node, container: container).modifier(style))
        // `NodeView` sets the id too, but there a `ScrollViewReader` only finds it once the row has been built.
        if case .element(_, let explicitID, _) = child.id {
            row.id(explicitID)
        } else {
            row
        }
    }

    /// A child that is one row, for a `ForEach` that has nothing else in it.
    ///
    /// Here is no `if` and no `id`. With one of them, SwiftUI goes through all rows of a long list at each change, and on
    /// macOS 27.0 a drag does not offer a `reorderable` row as an item. So every row has a tag, also where nothing asks
    /// for it.
    private func typedRow<Picture: FyreDragPicture>(_ child: FyreNode, in container: FyreRowContainer, _: Picture.Type) -> some View {
        FyreTypedRow(
            row: FyreRow(node: child, container: container),
            style: FyreRowStyle<Picture>(row: child, container: container),
            hasStyleInSwift: hasStyleInSwift(child, in: container)
        )
    }

    /// Only for a list, see ``isSplit``.
    private func typedRows(at range: Range<Int>, in container: FyreRowContainer) -> some View {
        editable(ForEach(Array(items[range])) { typedRow($0.node, in: container, ListDragPicture.self) }, firstIndex: range.lowerBound)
    }

    private func openRows(at range: Range<Int>) -> some View {
        editable(ForEach(Array(items[range])) { openRows($0) }, firstIndex: range.lowerBound)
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
        let holdsRows = child.kind == .element && (child.tagName == "Section" || child.isGroup)
        // A `<DisclosureGroup>` is a row itself, and what it holds are rows too. Each needs its tag for the selection.
        let isOutline = child.tagName == "DisclosureGroup" && container?.isSelectable == true
        var childContainer = holdsRows || isOutline ? container : nil
        let _ = childContainer?.groups.append(child)
        let row = NodeView(node: child)
            .environment(\.fyreRowContainer, childContainer)
            .environment(\.fyreDynamicListActions, FyreDynamicListActions())
        if holdsRows {
            row
        } else if let container, !container.isList, NodeContent.isMeasured(child) {
            row.background { if container.isForm || child.isScrollTarget { FyreRowID.place(of: child) } }
        } else {
            tagged(child, row)
        }
    }

    /// A row with the tag that the selection of a `<List>` finds it by.
    @ViewBuilder
    private func tagged(_ child: FyreNode, _ row: some View) -> some View {
        if container?.isSelectable == true, let value = child.rowValue {
            row.tag(value)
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

    private func runs(from first: Int) -> [Run] {
        var runs: [Run] = []
        var rowRuns = 0
        var start = first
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

    /// The place of a row for the page, which also counts the hidden ones and each `<EmptyView>`.
    private func positionInPage(of index: Int) -> Int {
        let siblings = parent.children
        let end = items.indices.contains(index) ? siblings.firstIndex { $0 === items[index].node } : nil
        return index + siblings[..<(end ?? siblings.endIndex)].count {
            ($0.isHidden || $0.isEmptyView)
                && ($0.templateName == nil || (parent.tagName == "Section" && $0.templateName == "content"))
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
    let container: FyreRowContainer

    var body: some View {
        // The stack is the one view. SwiftUI looks inside when the row is near the screen.
        let stack = container.axis == .horizontal ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
        stack { content }
            .background { if !container.isList, node.isScrollTarget { FyreRowID.place(of: node) } }
    }

    var content: some View {
        NodeView(node: node)
            .environment(\.fyreRowContainer, nil)
            .environment(\.fyreDynamicListActions, FyreDynamicListActions())
    }
}

/// A row that also passes on what the Swift code of an element of the app says to the list, such as `listRowBackground`.
/// Its type says that it is one view.
private struct FyreTypedRow<Picture: FyreDragPicture>: View {
    let row: FyreRow
    let style: FyreRowStyle<Picture>
    /// Then SwiftUI has to build the row to know its style.
    let hasStyleInSwift: Bool

    var body: some View {
        // Unlike `Group(subviews:)`, this has a type that says how many views it shows.
        _VariadicView.Tree(Root(row: row, style: style)) {
            if hasStyleInSwift {
                row.content.modifier(style)
            }
        }
    }

    private struct Root: _VariadicView.ViewRoot {
        let row: FyreRow
        let style: FyreRowStyle<Picture>

        func body(children: _VariadicView.Children) -> some View {
            SwiftUI.VStack {
                if children.isEmpty {
                    row
                } else {
                    children
                }
            }
            .modifier(style.passingOn(children.first))
            .tag(children.first?.stringTag ?? row.node.rowValue ?? "")
        }
    }
}
