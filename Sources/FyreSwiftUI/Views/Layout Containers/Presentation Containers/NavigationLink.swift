//
//  NavigationLink.swift
//  FyreSwiftUI
//

import Foundation
import SwiftUI

/// A control users can tap to navigate within a `NavigationStack` or trigger engine URL navigation.
///
/// Supports three modes:
/// 1. URL-driven navigation via `destination="/path"` (or full URL). The app's own sites open in the tab, and every
///    other website in the browser.
/// 2. Value-based navigation via `value="..."`, pairing with `.navigationDestination(for:)`.
/// 3. Declarative client-only navigation via `<... template="destination">` and `<... template="label">` / children.
struct NavigationLink: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreInsideCoordinatedNavigationStack) private var insideCoordinatedNavigationStack
    @Environment(\.openURL) private var openURL

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var resolvedNamespace: Namespace.ID? {
        fyreNamespace ?? fyreContext.namespace
    }

    private var destinationURLString: String? {
        node.attributeValue(for: "destination")
    }

    private var pageURL: URL? {
        FyreControlHelpers.pageURL(of: node, in: activeSession)
    }

    private var value: String? {
        node.attributeValue(for: "value")
    }

    var body: some View {
        if let targetURL = node.safeURL(for: "destination", relativeTo: pageURL, context: .navigation, session: activeSession) {
            SwiftUI.Button {
                guard !node.isDisabled else { return }
                follow(targetURL)
            } label: {
                labelView
            }
        } else if let value {
            if insideCoordinatedNavigationStack || activeSession != nil {
                SwiftUI.Button {
                    guard !node.isDisabled else { return }
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    let lower = trimmed.lowercased()
                    if (trimmed.hasPrefix("/") || lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                       let targetURL = FyreNode.sanitizedURL(from: trimmed, relativeTo: pageURL, context: .navigation)
                    {
                        follow(targetURL)
                    } else {
                        FyreControlHelpers.activate(
                            node,
                            session: session,
                            fyreContext: fyreContext,
                            isFrozenSnapshot: isFrozenSnapshot
                        )
                        FyreControlHelpers.dispatchCustomEvent(
                            node,
                            name: "navigate",
                            detail: ["value": value],
                            isFromUser: true,
                            session: session,
                            fyreContext: fyreContext,
                            isFrozenSnapshot: isFrozenSnapshot
                        )
                    }
                } label: {
                    labelView
                }
            } else {
                SwiftUI.NavigationLink(value: value) {
                    labelView
                }
            }
        } else if node.hasTemplate("destination") {
            SwiftUI.NavigationLink {
                SwiftUI.Group {
                    if let activeSession {
                        node.childrenViews(in: "destination")
                            .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                    } else {
                        node.childrenViews(in: "destination")
                    }
                }
                .environment(\.fyreOuterDepth, node.depth)
            } label: {
                labelView
            }
        } else {
            labelView
        }
    }

    /// Another website opens in the browser, where the user sees its address.
    private func follow(_ url: URL) {
        if let engine = activeSession?.engine, !engine.isOwnSite(url.absoluteString) {
            openURL(url)
            return
        }
        FyreControlHelpers.navigate(
            node,
            to: url,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    @ViewBuilder
    private var labelView: some View {
        SwiftUI.Group {
            if node.hasTemplate("label") {
                node.childrenViews(in: "label")
            } else if Self.hasRenderableLabelChildren(in: node) {
                node.childrenViews()
            } else if let title = node.attributeValue(for: "title") {
                SwiftUI.Text(title)
            } else if let destinationURLString = destinationURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !destinationURLString.isEmpty
            {
                SwiftUI.Text(destinationURLString)
            } else {
                EmptyView()
            }
        }
    }

    @MainActor
    static func hasRenderableLabelChildren(in node: FyreNode) -> Bool {
        !node.renderableNonTemplateChildren().isEmpty
    }
}
