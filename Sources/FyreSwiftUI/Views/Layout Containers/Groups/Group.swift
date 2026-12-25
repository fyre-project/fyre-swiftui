//
//  Group.swift
//  FyreSwiftUI
//

import SwiftUI

/// A collection of elements, also for `<WebForm>`.
struct Group: View {
    private let node: FyreNode
    private let children: ChildViews

    @Environment(\.fyreRowContainer) private var rowContainer
    @Environment(\.fyreDynamicListActions) private var dynamicListActions

    /// Reads the element here, for ``NodeContent``. If `body` did, SwiftUI would follow the element once more.
    init(node: FyreNode) {
        self.node = node
        children = ChildViews(nodes: node.disambiguatedNonTemplateChildren())
    }

    private var ownsDynamicListActions: Bool {
        dynamicListActions.onDelete?.ownerNodeID == node.id
            || dynamicListActions.onMove?.ownerNodeID == node.id
            || dynamicListActions.onInsert?.ownerNodeID == node.id
            || dynamicListActions.reorderable?.ownerNodeID == node.id
    }

    var body: some View {
        SwiftUI.Group {
            if rowContainer != nil || ownsDynamicListActions {
                FyreRows(parent: node, container: rowContainer, isEditable: ownsDynamicListActions)
            } else {
                children
                    .environment(\.fyreDynamicListActions, FyreDynamicListActions())
            }
        }
    }
}
