//
//  GridRow.swift
//  FyreSwiftUI
//

import SwiftUI

/// A row of items in a grid.
struct GridRow: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: VerticalAlignment? {
        node.words(for: "alignment", VerticalAlignmentParseStrategy(), session: session)
    }

    var body: some View {
        SwiftUI.GridRow(alignment: alignment) {
            node.childrenViews()
        }
    }
}
