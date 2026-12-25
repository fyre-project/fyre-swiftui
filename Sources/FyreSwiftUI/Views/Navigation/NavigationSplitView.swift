//
//  NavigationSplitView.swift
//  FyreSwiftUI
//

import SwiftUI

/// Multi-column navigation container supporting 2-column and 3-column layouts.
struct NavigationSplitView: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreEntryToLeave) private var entryToLeave
    @Environment(\.fyreNearestStack) private var nearestStack
    @State private var columnVisibility: NavigationSplitViewVisibility

    init(node: FyreNode) {
        self.node = node
        let initial = node.attributeValue(
            for: "columnVisibility",
            strategy: NavigationSplitViewVisibilityParseStrategy()
        ) ?? .automatic
        self._columnVisibility = State(initialValue: initial)
    }

    private var requestedVisibility: NavigationSplitViewVisibility? {
        node.attributeValue(for: "columnVisibility", strategy: NavigationSplitViewVisibilityParseStrategy())
    }

    private var hasSidebar: Bool {
        node.hasTemplate("sidebar")
    }

    private var hasContent: Bool {
        node.hasTemplate("content")
    }

    private var hasDetail: Bool {
        node.hasTemplate("detail")
    }

    var body: some View {
        splitViewContent
            .environment(\.fyreEntryToLeave, nil)
            // A column without a stack opens what is inside of a link in the next column.
            .environment(\.fyreNearestStack, nearestStack?.id == .app ? nearestStack : nil)
            .onEveryChange(of: node.instanceID) { _, _ in
                // What the user has hidden stays hidden if the page does not say what it wants.
                if let requestedVisibility { columnVisibility = requestedVisibility }
            }
            .onEveryChange(of: node.attributeValue(for: "columnVisibility")) { _, newRaw in
                if newRaw == nil {
                    if columnVisibility != .automatic {
                        columnVisibility = .automatic
                    }
                } else if let requestedVisibility, columnVisibility != requestedVisibility {
                    columnVisibility = requestedVisibility
                }
            }
            .onEveryChange(of: columnVisibility) { _, newValue in
                guard node.attributes["columnVisibility"] != nil else { return }
                let currentAttrVisibility = requestedVisibility
                guard newValue != currentAttrVisibility else { return }
                let serialized = Self.serializeVisibility(newValue)
                FyreControlHelpers.dispatchCustomEvent(
                    node,
                    name: "change",
                    detail: [
                        "attribute": "columnVisibility",
                        "value": serialized
                    ],
                    isFromUser: false,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
    }

    @ViewBuilder
    private var splitViewContent: some View {
        if hasContent {
            // 3-column layout: sidebar + content + detail
            SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                SwiftUI.Group {
                    if hasSidebar {
                        node.childrenViews(in: "sidebar")
                    } else {
                        node.childrenViews()
                    }
                }
                .toolbar { FyreBackButton(entry: entryToLeave, session: session) }
            } content: {
                node.childrenViews(in: "content")
            } detail: {
                SwiftUI.Group {
                    if hasDetail {
                        node.childrenViews(in: "detail")
                    } else if hasSidebar {
                        node.childrenViews()
                    } else {
                        EmptyView()
                    }
                }
            }
        } else if hasSidebar || hasDetail {
            // 2-column layout with explicit template slots
            SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                SwiftUI.Group {
                    if hasSidebar {
                        node.childrenViews(in: "sidebar")
                    } else {
                        node.childrenViews()
                    }
                }
                .toolbar { FyreBackButton(entry: entryToLeave, session: session) }
            } detail: {
                SwiftUI.Group {
                    if hasDetail {
                        node.childrenViews(in: "detail")
                    } else {
                        node.childrenViews()
                    }
                }
            }
        } else {
            // Graceful fallback when template slots are omitted: assign positional renderable children
            let children = Self.positionalChildren(for: node)
            if children.count >= 3 {
                SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                    NodeView(node: children[0]).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } content: {
                    NodeView(node: children[1])
                } detail: {
                    ForEach(FyreNode.disambiguatedChildren(Array(children.dropFirst(2)))) { item in
                        NodeView(node: item.node)
                    }
                }
            } else if children.count == 2 {
                SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                    NodeView(node: children[0]).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } detail: {
                    NodeView(node: children[1])
                }
            } else if let first = children.first {
                SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                    NodeView(node: first).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } detail: {
                    EmptyView()
                }
            } else {
                SwiftUI.NavigationSplitView(columnVisibility: $columnVisibility) {
                    EmptyView()
                } detail: {
                    EmptyView()
                }
            }
        }
    }

    @MainActor
    static func positionalChildren(for node: FyreNode) -> [FyreNode] {
        node.renderableNonTemplateChildren()
    }

    static func serializeVisibility(_ visibility: NavigationSplitViewVisibility) -> String {
        switch visibility {
        case .all:
            return "all"
        case .doubleColumn:
            return "doubleColumn"
        case .detailOnly:
            return "detailOnly"
        case .automatic:
            return "automatic"
        default:
            return "automatic"
        }
    }
}

struct NavigationSplitViewVisibilityParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> NavigationSplitViewVisibility {
        switch FyreContainerParsing.normalizeToken(value) {
        case "all":
            return .all
        case "doubleColumn":
            return .doubleColumn
        case "detailOnly":
            return .detailOnly
        case "automatic":
            return .automatic
        default:
            throw FyreContainerParseError.invalidValue(value)
        }
    }
}
