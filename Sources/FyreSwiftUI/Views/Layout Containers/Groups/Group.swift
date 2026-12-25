//
//  Group.swift
//  FyreSwiftUI
//

import SwiftUI

/// A collection of elements, also for `<WebForm>`.
struct Group: View {
    let node: FyreNode

    @Environment(\.fyreRowContainer) private var rowContainer
    @Environment(\.fyreDynamicListActions) private var dynamicListActions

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
                node.childrenViews()
                    .environment(\.fyreDynamicListActions, FyreDynamicListActions())
            }
        }
    }
}
