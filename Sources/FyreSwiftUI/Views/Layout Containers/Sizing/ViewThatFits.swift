//
//  ViewThatFits.swift
//  FyreSwiftUI
//

import SwiftUI

/// Chooses the first child that fits in the available space.
struct ViewThatFits: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var axes: Axis.Set {
        node.words(for: "axes", AxisSetParseStrategy(), session: session) ?? [.horizontal, .vertical]
    }

    var body: some View {
        SwiftUI.ViewThatFits(in: axes) {
            node.childrenViews()
        }
    }
}
