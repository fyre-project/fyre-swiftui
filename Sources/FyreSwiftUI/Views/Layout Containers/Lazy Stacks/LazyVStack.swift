//
//  LazyVStack.swift
//  FyreSwiftUI
//

import SwiftUI

/// Vertical stack that creates views lazily.
struct LazyVStack: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: HorizontalAlignment {
        node.words(for: "alignment", HorizontalAlignmentParseStrategy(), session: session) ?? .center
    }

    private var spacing: CGFloat? {
        FyreNumberParsing.parseFiniteCGFloat(node.attributeValue(for: "spacing"))
    }

    private var pinnedViews: PinnedScrollableViews {
        node.words(for: "pinnedViews", PinnedScrollableViewsParseStrategy(), session: session) ?? []
    }

    var body: some View {
        SwiftUI.LazyVStack(
            alignment: alignment,
            spacing: spacing,
            pinnedViews: pinnedViews
        ) {
            FyreRows(parent: node, container: FyreRowContainer(axis: .vertical))
        }
    }
}
