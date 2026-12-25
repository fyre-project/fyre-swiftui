//
//  LazyVGrid.swift
//  FyreSwiftUI
//

import SwiftUI

/// Grid that grows vertically.
struct LazyVGrid: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var columns: [GridItem] {
        GridItemParseStrategy.resolveGridItems(
            attributeName: "columns",
            on: node,
            session: session
        )
    }

    private var alignment: HorizontalAlignment {
        node.attributeValue(for: "alignment", strategy: HorizontalAlignmentParseStrategy()) ?? .center
    }

    private var spacing: CGFloat? {
        node.nonNegativeCGFloat(for: "spacing")
    }

    private var pinnedViews: PinnedScrollableViews {
        node.attributeValue(for: "pinnedViews", strategy: PinnedScrollableViewsParseStrategy()) ?? []
    }

    var body: some View {
        SwiftUI.LazyVGrid(
            columns: columns,
            alignment: alignment,
            spacing: spacing,
            pinnedViews: pinnedViews
        ) {
            FyreRows(parent: node, container: FyreRowContainer(axis: .vertical))
        }
    }
}

struct HorizontalAlignmentParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> HorizontalAlignment {
        switch FyreContainerParsing.normalizeToken(value) {
        case "leading":
            return .leading
        case "center":
            return .center
        case "trailing":
            return .trailing
        #if !os(tvOS) && !os(watchOS)
        case "listRowSeparatorLeading":
            return .listRowSeparatorLeading
        case "listRowSeparatorTrailing":
            return .listRowSeparatorTrailing
        #endif
        default:
            throw FyreContainerParseError.invalidValue(value)
        }
    }
}
