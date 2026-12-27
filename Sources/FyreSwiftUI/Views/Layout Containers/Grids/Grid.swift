//
//  Grid.swift
//  FyreSwiftUI
//

import SwiftUI

/// Align elements along two dimensions.
struct Grid: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: Alignment {
        node.words(for: "alignment", AlignmentParseStrategy(), session: session) ?? .center
    }

    private var horizontalSpacing: CGFloat? {
        FyreNumberParsing.parseFiniteCGFloat(node.attributeValue(for: "horizontalSpacing"))
    }

    private var verticalSpacing: CGFloat? {
        FyreNumberParsing.parseFiniteCGFloat(node.attributeValue(for: "verticalSpacing"))
    }

    var body: some View {
        SwiftUI.Grid(
            alignment: alignment,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing
        ) {
            node.childrenViews()
        }
    }
}
