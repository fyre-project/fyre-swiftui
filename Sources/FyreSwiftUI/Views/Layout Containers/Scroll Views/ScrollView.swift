//
//  ScrollView.swift
//  FyreSwiftUI
//

import SwiftUI

/// A view that lets its contents be scrolled if larger than the available space.
struct ScrollView: View {
    let node: FyreNode

    @MainActor
    static func resolveAxes(for node: FyreNode) -> Axis.Set {
        let strategy = AxisSetParseStrategy()
        return node.attributeValue(for: "axes", strategy: strategy)
            ?? node.attributeValue(for: "axis", strategy: strategy)
            ?? .vertical
    }

    private var axes: Axis.Set {
        Self.resolveAxes(for: node)
    }

    private var showsIndicators: Bool {
        node.explicitBool(for: "showsIndicators") ?? true
    }

    private var scrollPosition: String? {
        node.attributeValue(for: "scrollPosition")
    }

    private var scrollPositionAnchor: UnitPoint? {
        node.attributeValue(for: "scrollPositionAnchor", strategy: UnitPointParseStrategy())
    }

    var body: some View {
        SwiftUI.ScrollViewReader { proxy in
            SwiftUI.ScrollView(
                axes,
                showsIndicators: showsIndicators
            ) {
                node.childrenViews()
            }
            .onAppear { scroll(to: scrollPosition, anchor: scrollPositionAnchor, with: proxy) }
            .onChange(of: scrollPosition) { _, newValue in
                scroll(to: newValue, anchor: scrollPositionAnchor, with: proxy)
            }
            .onChange(of: scrollPositionAnchor) { _, newAnchor in
                scroll(to: scrollPosition, anchor: newAnchor, with: proxy)
            }
        }
        .modifier(FyreScrollContainer(node: node))
    }

    private func scroll(to id: String?, anchor: UnitPoint?, with proxy: ScrollViewProxy) {
        guard let id, !id.isEmpty else { return }
        var nodes = [node]
        while let next = nodes.popLast() {
            if next.explicitID == id { return proxy.scrollTo(next, anchor: anchor) }
            nodes += next.children.reversed()
        }
        // An id that the style of an element sets.
        proxy.scrollTo(id, anchor: anchor)
    }
}

struct AxisSetParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> Axis.Set {
        let tokens = FyreContainerParsing.splitOptionTokens(value)
        guard !tokens.isEmpty else {
            throw FyreContainerParseError.invalidValue(value)
        }

        var result: Axis.Set = []
        for token in tokens {
            switch token {
            case "horizontal":
                result.insert(.horizontal)
            case "vertical":
                result.insert(.vertical)
            case "all":
                result.insert([.horizontal, .vertical])
            default:
                throw FyreContainerParseError.invalidValue(value)
            }
        }
        return result
    }
}

struct UnitPointParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> UnitPoint {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw FyreContainerParseError.invalidValue(value)
        }

        if trimmed.contains(",") {
            var inner = trimmed
            if inner.hasPrefix("(") && inner.hasSuffix(")") {
                inner = String(inner.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let parts = inner.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2 else {
                throw FyreContainerParseError.invalidValue(value)
            }
            var xToken = parts[0]
            var yToken = parts[1]
            if xToken.hasPrefix("x:") {
                xToken = xToken.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if yToken.hasPrefix("y:") {
                yToken = yToken.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let x = FyreNumberParsing.parseDouble(xToken),
                  let y = FyreNumberParsing.parseDouble(yToken)
            else {
                throw FyreContainerParseError.invalidValue(value)
            }
            return UnitPoint(x: x, y: y)
        }

        switch FyreContainerParsing.normalizeToken(trimmed) {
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
            throw FyreContainerParseError.invalidValue(value)
        }
    }
}
