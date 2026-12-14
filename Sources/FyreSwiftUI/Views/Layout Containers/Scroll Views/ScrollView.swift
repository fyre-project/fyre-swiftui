//
//  ScrollView.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// A view that lets its contents be scrolled if larger than the available space.
///
/// Reports live scroll geometry (`contentOffset`, `contentSize`, `visibleRect.size`)
/// into `session.geometry` via `.onScrollGeometryChange(for: FyreScrollMetrics.self)`.
struct ScrollView: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var nativeScrollPosition = SwiftUI.ScrollPosition()
    @State private var lastProcessedScrollCommandID: UInt64 = 0

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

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
        node.attributeValue(for: "showsIndicators") != "false"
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
                    .environment(\.fyreStackAxis, nil)
            }
            .scrollPosition($nativeScrollPosition)
            .onScrollGeometryChange(for: FyreScrollMetrics.self) { geometry in
                func finite(_ value: CGFloat) -> Double {
                    let converted = Double(value)
                    return converted.isFinite ? converted : 0
                }
                return FyreScrollMetrics(
                    offsetX: finite(geometry.contentOffset.x),
                    offsetY: finite(geometry.contentOffset.y),
                    contentWidth: finite(geometry.contentSize.width),
                    contentHeight: finite(geometry.contentSize.height),
                    viewportWidth: finite(geometry.visibleRect.size.width),
                    viewportHeight: finite(geometry.visibleRect.size.height)
                )
            } action: { _, newMetrics in
                guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
                guard let activeSession,
                      activeSession.store.node(for: node.id) === node
                else {
                    return
                }
                activeSession.geometry.updateScroll(node.id, metrics: newMetrics)
                activeSession.notifyLayoutUpdated()
            }
            .onAppear {
                guard let scrollPosition, !scrollPosition.isEmpty else { return }
                proxy.scrollTo(scrollPosition, anchor: scrollPositionAnchor)
            }
            .onChange(of: scrollPosition) { _, newValue in
                guard let newValue, !newValue.isEmpty else { return }
                proxy.scrollTo(newValue, anchor: scrollPositionAnchor)
            }
            .onChange(of: scrollPositionAnchor) { _, newAnchor in
                guard let scrollPosition, !scrollPosition.isEmpty else { return }
                proxy.scrollTo(scrollPosition, anchor: newAnchor)
            }
            .onChange(of: activeSession?.latestScrollCommand?.id) { _, _ in
                guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot,
                      let activeSession
                else {
                    return
                }
                let pending = activeSession.scrollCommands.filter { $0.id > lastProcessedScrollCommandID }
                if !pending.isEmpty {
                    for command in pending {
                        lastProcessedScrollCommandID = command.id
                        handleScrollCommand(command, proxy: proxy, session: activeSession)
                    }
                } else if let command = activeSession.latestScrollCommand,
                          command.id != lastProcessedScrollCommandID
                {
                    lastProcessedScrollCommandID = command.id
                    handleScrollCommand(command, proxy: proxy, session: activeSession)
                }
            }
        }
    }

    private func handleScrollCommand(
        _ command: FyreScrollCommand,
        proxy: ScrollViewProxy,
        session: FyreTabSession
    ) {
        switch command.target {
        case let .offset(containerNodeID, x, y):
            let matchesThisContainer = containerNodeID == node.id
                || containerNodeID == session.store.root?.id
            guard matchesThisContainer else { return }
            let point = CGPoint(x: CGFloat(x), y: CGFloat(y))
            if command.animated {
                withAnimation {
                    nativeScrollPosition.scrollTo(point: point)
                }
            } else {
                nativeScrollPosition.scrollTo(point: point)
            }

        case let .node(targetNodeID, anchor):
            guard let targetNode = session.store.node(for: targetNodeID),
                  Self.isDescendant(targetNode, of: node)
            else {
                return
            }
            let unitPoint = Self.unitPoint(for: anchor)
            let performScroll = {
                // `NodeView` attaches `.id(explicitID)` (a `String`) for elements with a non-empty
                // `id="..."` attribute except `<NavigationStack>`. All other nodes (un-ID'd elements,
                // text nodes, and `<NavigationStack>`) are keyed by their `ForEach` `FyreRenderID`.
                if targetNode.kind == .element,
                   targetNode.tagName != "NavigationStack",
                   let explicitID = targetNode.explicitID,
                   !explicitID.isEmpty
                {
                    proxy.scrollTo(explicitID, anchor: unitPoint)
                } else {
                    proxy.scrollTo(Self.resolvedRenderID(for: targetNode), anchor: unitPoint)
                }
            }
            if command.animated {
                withAnimation {
                    performScroll()
                }
            } else {
                performScroll()
            }
        }
    }

    private static func resolvedRenderID(for targetNode: FyreNode) -> FyreRenderID {
        let base = targetNode.baseRenderID
        if case .node = base {
            // `FyreNodeID` is unique across the document, so duplicateOrdinal is always 0.
            return base
        }
        if let parent = targetNode.parent {
            let siblings: [FyreNode.DisambiguatedChildNode]
            if let template = targetNode.templateName {
                siblings = FyreNode.disambiguatedChildren(parent.childNodes(in: template))
            } else {
                siblings = parent.disambiguatedNonTemplateChildren()
            }
            if let match = siblings.first(where: { $0.node === targetNode }) {
                return match.id
            }
        }
        return base
    }

    private static func isDescendant(_ candidate: FyreNode, of ancestor: FyreNode) -> Bool {
        var cursor = candidate.parent
        while let current = cursor {
            if current === ancestor {
                return true
            }
            cursor = current.parent
        }
        return false
    }

    private static func unitPoint(for anchor: FyreScrollAnchor) -> UnitPoint? {
        switch anchor {
        case .top: return .top
        case .center: return .center
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        case .nearest: return nil
        }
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
