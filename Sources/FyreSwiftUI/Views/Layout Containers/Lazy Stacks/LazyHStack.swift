//
//  LazyHStack.swift
//  FyreSwiftUI
//

import SwiftUI

/// Horizontal stack that creates views lazily.
struct LazyHStack: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var alignment: VerticalAlignment {
        node.words(for: "alignment", VerticalAlignmentParseStrategy(), session: session) ?? .center
    }

    private var spacing: CGFloat? {
        FyreNumberParsing.parseFiniteCGFloat(node.attributeValue(for: "spacing"))
    }

    private var pinnedViews: PinnedScrollableViews {
        node.words(for: "pinnedViews", PinnedScrollableViewsParseStrategy(), session: session) ?? []
    }

    var body: some View {
        SwiftUI.LazyHStack(
            alignment: alignment,
            spacing: spacing,
            pinnedViews: pinnedViews
        ) {
            FyreRows(parent: node, container: FyreRowContainer(axis: .horizontal))
        }
    }
}

struct VerticalAlignmentParseStrategy: PlainWords {
    static let expected = "top, center, bottom, firstTextBaseline or lastTextBaseline"

    func parse(_ value: String) throws -> VerticalAlignment {
        switch value.word {
        case "bottom":
            return .bottom
        case "center":
            return .center
        case "top":
            return .top
        case "firstTextBaseline":
            return .firstTextBaseline
        case "lastTextBaseline":
            return .lastTextBaseline
        default:
            throw PlainWordsError.unknown
        }
    }
}

struct PinnedScrollableViewsParseStrategy: PlainWords {
    static let expected = "sectionHeaders, sectionFooters, both with a comma, or all"

    func parse(_ value: String) throws -> PinnedScrollableViews {
        var result: PinnedScrollableViews = []
        for word in value.words {
            switch word {
            case "sectionFooters":
                result.insert(.sectionFooters)
            case "sectionHeaders":
                result.insert(.sectionHeaders)
            case "all":
                result.insert([.sectionFooters, .sectionHeaders])
            default:
                throw PlainWordsError.unknown
            }
        }
        return result
    }
}
