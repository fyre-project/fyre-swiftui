//
//  NavigationLink.swift
//  FyreSwiftUI
//

import Foundation
import SwiftUI

/// Leads to another page, which slides in from the side.
///
/// The page hears a tap as a `click`, and a script can stop it. If none does, the engine opens the address. Without an address, only a
/// script knows where the link leads.
///
/// ## Attributes
/// * `destination` - Where the link leads. The address can be relative to the page. Another website opens in the browser.
/// * `title` - The label, if the element has no children.
///
/// An element with `template="destination"` in it is a view that the page has already. The client opens it by itself, and the page hears
/// nothing.
struct NavigationLink: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNearestStack) private var nearestStack

    private var address: String? {
        let address = node.attributeValue(for: "destination")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return address?.isEmpty == false ? address : nil
    }

    var body: some View {
        if address == nil, node.attributeValue(for: "value") == nil, node.hasTemplate("destination") {
            // The view is an item of the stack, or SwiftUI closes it when a page appears in front of it.
            let id = FyreOpenedView.ID(of: node, template: "destination")
            if let nearestStack, nearestStack.takesItems {
                SwiftUI.NavigationLink(value: FyreStackItem.view(id)) { labelView }
            } else if let nearestStack {
                SwiftUI.Button { (session ?? fyreContext.session)?.openLink(id, in: nearestStack.id) } label: { labelView }
            } else {
                SwiftUI.NavigationLink {
                    node.childrenViews(in: "destination")
                        .opened(by: node)
                        .environment(\.fyreIsInToolbar, false)
                } label: {
                    labelView
                }
            }
        } else {
            SwiftUI.Button {
                guard !node.isDisabled else { return }
                FyreControlHelpers.activate(node, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
            } label: {
                labelView
            }
        }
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
            } else if let address {
                SwiftUI.Text(address)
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
