//
//  NavigationLink.swift
//  FyreSwiftUI
//

import FyreBridge
import Foundation
import SwiftUI

/// Leads to another page, which slides in from the side.
///
/// The page hears a tap as a `click`, and a script can stop it. If none does, the engine opens the address. Without an address, only a
/// script knows where the link leads.
///
/// It looks like SwiftUI's own link, in a list with its arrow. One to another website or to a place on the page has no arrow, because
/// nothing slides in. The modifier `navigationLinkIndicatorVisibility` counts more.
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
    @Environment(\.fyreIsInStackOrColumn) private var isInStackOrColumn
    @Environment(\.fyreIsInMenu) private var isInMenu
    @Environment(\.navigationLinkIndicatorVisibility) private var arrow
    #if os(macOS)
    @Environment(\.fyreIsInList) private var isInList
    #endif

    private var activeSession: FyreTabSession? { session ?? fyreContext.session }

    var body: some View {
        if node.isLinkToPage || nearestStack?.takesItems == false {
            if isInStackOrColumn, !isInMenu {
                // A list says `.hidden` to its rows, and draws the arrows all the same. So a link with an arrow stays as it is.
                if arrow != .visible, activeSession?.opensPage(node) == false {
                    link.navigationLinkIndicatorVisibility(.hidden)
                } else {
                    link
                }
            } else {
                SwiftUI.Button(action: tap) { labelView }
            }
        } else if nearestStack != nil {
            // The view is an item of the stack, or SwiftUI closes it when a page appears in front of it.
            SwiftUI.NavigationLink(value: FyreStackItem.view(node.viewOfLink)) { labelView }
        } else {
            SwiftUI.NavigationLink {
                node.childrenViews(in: "destination")
                    .opened(by: node)
                    .environment(\.fyreIsInToolbar, false)
            } label: {
                labelView
            }
        }
    }

    @ViewBuilder
    private var link: some View {
        #if os(macOS)
        if isInList {
            // There, a link that only asks opens its view all the same. If it has a value, the list selects the row, and nothing opens.
            SwiftUI.NavigationLink(value: FyreLinkInList(node)) { labelView }
                // The list says nothing when the user clicks a row that is selected already, or uses VoiceOver.
                .simultaneousGesture(TapGesture().onEnded(tap))
                .accessibilityAction { tap() }
        } else {
            LinkThatAsks(ask: tap) { labelView }
        }
        #else
        LinkThatAsks(ask: tap) { labelView }
        #endif
    }

    private func tap() {
        node.followLink(in: session, stack: nearestStack, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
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
            } else if let address = node.linkAddress {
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

/// SwiftUI's own link, which opens nothing by itself.
///
/// Only the older one of its links asks before it opens something, with `isActive`. SwiftUI warns of that, unless `body` is deprecated, too.
private struct LinkThatAsks<Label: View>: View {
    let ask: () -> Void
    @ViewBuilder let label: Label

    /// An iPhone lets go of the row when the link updates.
    @State private var taps = 0

    @available(iOS, deprecated: 16.0)
    @available(macOS, deprecated: 13.0)
    @available(tvOS, deprecated: 16.0)
    @available(watchOS, deprecated: 9.0)
    @available(visionOS, deprecated: 1.0)
    var body: some View {
        let _ = taps
        SwiftUI.NavigationLink(isActive: Binding(get: { false }, set: { isActive in
            guard isActive else { return }
            taps += 1
            ask()
        })) {
            EmptyView()
        } label: {
            label
        }
    }
}

extension FyreNode {
    /// Where a `<NavigationLink>` leads.
    fileprivate var linkAddress: String? {
        let address = attributeValue(for: "destination")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return address?.isEmpty == false ? address : nil
    }

    /// Whether the page hears of this `<NavigationLink>`. It does not if the link has its view inside.
    fileprivate var isLinkToPage: Bool {
        linkAddress != nil || attributeValue(for: "value") != nil || !hasTemplate("destination")
    }

    /// The view inside of this `<NavigationLink>`.
    fileprivate var viewOfLink: FyreOpenedView.ID { FyreOpenedView.ID(of: self, template: "destination") }

    /// The user has chosen this `<NavigationLink>`. In a list on a Mac, one click can come twice: from the link and from the list.
    func followLink(
        in session: FyreTabSession?, stack: FyreNearestStack?, fyreContext: FyreRenderContext, isFrozenSnapshot: Bool
    ) {
        let activeSession = session ?? fyreContext.session
        guard !ancestors.contains(where: \.isDisabled), activeSession?.hasJustActivated != true else { return }
        if isLinkToPage {
            FyreControlHelpers.activate(self, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
        } else if let stack, !stack.takesItems {
            activeSession?.openLink(viewOfLink, in: stack.id)
        }
    }
}

extension FyreTabSession {
    /// Whether a link opens another page in the app, and not another website or a place on its own page. Where one without an address
    /// leads, only a script knows.
    func opensPage(_ link: FyreNode) -> Bool {
        guard let address = link.linkAddress else { return true }
        // Nearly every address is a path on the same site.
        if address.hasPrefix("/"), !address.contains("#"), !["/", "\\"].contains(address.dropFirst().first) { return true }
        guard let page = pageURL(of: link), let target = FyreAddress(address, relativeTo: page)?.url.absoluteString,
              engine.isOwnSite(target) else { return false }
        return !target.contains("#") || target.prefix { $0 != "#" } != page.absoluteString.prefix { $0 != "#" }
    }
}

extension EnvironmentValues {
    /// Whether an element is in a column of a split view.
    @Entry var fyreIsInColumn = false
    @Entry var fyreIsInList = false

    /// Without a stack around it, or a next column, SwiftUI turns its own link off.
    var fyreIsInStackOrColumn: Bool { fyreNearestStack?.isAround ?? fyreIsInColumn }
}

/// The link in a row of a `<List>` on a Mac. The list knows the row by it.
struct FyreLinkInList: Hashable {
    /// With it, the row stays selected when the next page brings the same list.
    private let address: String?
    /// The element of a link without an address.
    private let nodeID: FyreNodeID?

    /// `nil` stands for all rows without a link.
    @MainActor
    init(_ link: FyreNode?) {
        address = link?.linkAddress
        nodeID = address == nil ? link?.id : nil
    }
}
