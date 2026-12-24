//
//  ControlLabel.swift
//  FyreSwiftUI
//

import SwiftUI

/// The label of a button, a toggle or a menu.
///
/// Whenever anything on the screen changes, SwiftUI takes a label in a `ForEach` for a new one. In a control group, it then
/// builds all controls again, and on Vision Pro their text gets another color. So there, the only child stands alone.
struct ControlLabel: View {
    let children: [FyreNode.DisambiguatedChildNode]

    @Environment(\.fyreIsInMenu) private var isInMenu

    var body: some View {
        if isInMenu, children.count == 1 {
            NodeView(node: children[0].node)
        } else {
            ForEach(children) { NodeView(node: $0.node) }
        }
    }
}
