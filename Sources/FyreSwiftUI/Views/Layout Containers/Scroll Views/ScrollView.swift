//
//  ScrollView.swift
//  FyreSwiftUI
//

import SwiftUI

/// A view that lets its contents be scrolled if larger than the available space.
struct ScrollView: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    @MainActor
    static func resolveAxes(for node: FyreNode, session: FyreTabSession?) -> Axis.Set {
        node.reportUnknown("axis", instead: "axes", session: session)
        return node.words(for: "axes", AxisSetParseStrategy(), session: session) ?? .vertical
    }

    private var axes: Axis.Set {
        Self.resolveAxes(for: node, session: session)
    }

    private var showsIndicators: Bool {
        node.explicitBool(for: "showsIndicators", session: session) ?? true
    }

    var body: some View {
        SwiftUI.ScrollView(axes, showsIndicators: showsIndicators) {
            node.childrenViews()
        }
        .scrollContainer(for: node)
    }
}

struct AxisSetParseStrategy: PlainWords {
    static let expected = "horizontal, vertical, both with a comma, or all"

    func parse(_ value: String) throws -> Axis.Set {
        var result: Axis.Set = []
        for word in value.words {
            switch word {
            case "horizontal":
                result.insert(.horizontal)
            case "vertical":
                result.insert(.vertical)
            case "all":
                result.insert([.horizontal, .vertical])
            default:
                throw PlainWordsError.unknown
            }
        }
        return result
    }
}

struct UnitPointParseStrategy: PlainWords {
    static let expected = "a point such as topLeading, or 0.5,0"

    func parse(_ value: String) throws -> UnitPoint {
        let words = value.words
        if words.count == 2, let x = FyreNumberParsing.parseDouble(words[0]), let y = FyreNumberParsing.parseDouble(words[1]) {
            return UnitPoint(x: x, y: y)
        }
        switch value.word {
        case "zero":
            return .zero
        case "center":
            return .center
        case "leading":
            return .leading
        case "trailing":
            return .trailing
        case "top":
            return .top
        case "bottom":
            return .bottom
        case "topLeading":
            return .topLeading
        case "topTrailing":
            return .topTrailing
        case "bottomLeading":
            return .bottomLeading
        case "bottomTrailing":
            return .bottomTrailing
        default:
            throw PlainWordsError.unknown
        }
    }
}
