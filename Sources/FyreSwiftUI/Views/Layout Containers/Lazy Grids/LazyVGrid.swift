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
        node.gridItems(for: "columns", session: session)
    }

    private var alignment: HorizontalAlignment {
        node.words(for: "alignment", HorizontalAlignmentParseStrategy(), session: session) ?? .center
    }

    private var spacing: CGFloat? {
        node.nonNegativeCGFloat(for: "spacing", session: session)
    }

    private var pinnedViews: PinnedScrollableViews {
        node.words(for: "pinnedViews", PinnedScrollableViewsParseStrategy(), session: session) ?? []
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

struct HorizontalAlignmentParseStrategy: PlainWords {
    static let expected = "leading, center or trailing"
    static let wordsOfSomeSystems = ["listRowSeparatorLeading", "listRowSeparatorTrailing"]

    func parse(_ value: String) throws -> HorizontalAlignment {
        switch value.word {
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
            throw PlainWordsError.unknown
        }
    }
}
