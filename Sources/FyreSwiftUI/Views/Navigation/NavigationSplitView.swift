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
    /// What the user has chosen, until the page asks for something else.
    @State private var chosenVisibility: NavigationSplitViewVisibility?
    @State private var stack = NativeStack()

    /// SwiftUI gets the value of the page itself. If it only got a copy that follows, it could end with the wrong columns on
    /// macOS 15 when the page changes them several times in a frame.
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { chosenVisibility ?? requestedVisibility ?? .automatic }, set: { chosenVisibility = $0 })
    }

    /// The user goes back to an earlier column with the button of SwiftUI.
    private var shownColumn: Binding<NavigationSplitViewColumn> {
        Binding(get: { node.shownColumn }, set: { node.shownColumn = $0 })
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
            .environment(\.fyreStackOfColumns, stack)
            .environment(\.fyreIsInColumn, true)
            .onEveryChange(of: node.instanceID) {
                // What the user has hidden stays hidden if the page does not say what it wants.
                if requestedVisibility != nil { chosenVisibility = nil }
            }
            .onEveryChange(of: node.attributeValue(for: "columnVisibility")) { chosenVisibility = nil }
            .onEveryChange(of: columnVisibility.wrappedValue) { _, newValue in
                guard node.attributes["columnVisibility"] != nil, let session = session ?? fyreContext.session,
                      !session.drops("change", of: node, if: isFrozenSnapshot || fyreContext.isFrozenSnapshot) else { return }
                NodeAttributeReference<String>(attributeName: "columnVisibility").report(
                    Self.serializeVisibility(newValue), insteadOf: requestedVisibility.map(Self.serializeVisibility),
                    to: node, in: session, isFromUser: false
                )
            }
    }

    @ViewBuilder
    private var splitViewContent: some View {
        if hasContent {
            // 3-column layout: sidebar + content + detail
            SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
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
            SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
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
                SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
                    NodeView(node: children[0]).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } content: {
                    NodeView(node: children[1])
                } detail: {
                    ForEach(FyreNode.disambiguatedChildren(Array(children.dropFirst(2)))) { item in
                        NodeView(node: item.node)
                    }
                }
            } else if children.count == 2 {
                SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
                    NodeView(node: children[0]).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } detail: {
                    NodeView(node: children[1])
                }
            } else if let first = children.first {
                SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
                    NodeView(node: first).toolbar { FyreBackButton(entry: entryToLeave, session: session) }
                } detail: {
                    EmptyView()
                }
            } else {
                SwiftUI.NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: shownColumn) {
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
