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
/// An element with `template="destination"` in it is a view that the page has already. Without an address, the client opens it by itself, and
/// the page hears nothing. With one, the next screen shows it until the page is there.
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
    @Environment(\.fyreSelectedRows) private var selectedRows
    @Environment(\.fyreRow) private var row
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
                SwiftUI.Button { tap() } label: { labelView }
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
        if selectedRows != nil {
            // There, a link that only asks opens its view all the same. If it has a value, the list selects the row, and nothing opens.
            SwiftUI.NavigationLink(value: FyreLinkInList(node)) { labelView }
                // The list does not say that VoiceOver presses the link. On macOS 26, it does not hear a click that a gesture takes, either.
                .simultaneousGesture(TapGesture().onEnded { tap() }, including: listFollowsClick ? .subviews : .all)
                .accessibilityAction { tap() }
        } else {
            linkThatAsks
        }
        #else
        linkThatAsks
        #endif
    }

    private var linkThatAsks: some View {
        LinkThatAsks { letGo in
            guard tap(), let activeSession else { return letGo() }
            activeSession.letGoOfLink[node.id] = letGo
        } label: {
            labelView
        }
    }

    #if os(macOS)
    /// Whether the list follows this link when the user clicks it. It says nothing if the row is selected already, and it only knows the
    /// first link of a row. One to another website needs a click on the link itself.
    private var listFollowsClick: Bool {
        guard let row, row.linkInRow === node, activeSession?.opensPage(node) != false else { return false }
        return selectedRows?.isOnly(row) == false
    }
    #endif

    /// Returns whether the page hears a click.
    @discardableResult
    private func tap() -> Bool {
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
    /// On an iPhone, the row stays pressed until this calls the function that it gets.
    let ask: (_ letGo: @escaping @MainActor () -> Void) -> Void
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
            ask { taps += 1 }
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

    /// Whether the page has turned this element off, also with the modifier `disabled(true)`. A list follows a link without asking its view.
    private func isTurnedOff(in session: FyreTabSession?) -> Bool {
        isDisabled || hasEffectiveStyle && session?.engine.modifierParser.parse(for: self).viewModifiers.modifiers.contains {
            if case .disabled(true) as DisabledModifier = $0.modifier { true } else { false }
        } == true
    }

    /// The user has chosen this `<NavigationLink>`. In a list on a Mac, one click can come twice: from the link and from the list. Returns
    /// whether the page hears a click.
    @discardableResult
    func followLink(
        in session: FyreTabSession?, stack: FyreNearestStack?, fyreContext: FyreRenderContext, isFrozenSnapshot: Bool
    ) -> Bool {
        let activeSession = session ?? fyreContext.session
        guard activeSession?.hasJustActivated != true, !ancestors.contains(where: { $0.isTurnedOff(in: activeSession) }) else { return false }
        if isLinkToPage {
            return FyreControlHelpers.activate(self, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
        }
        if let stack, !stack.takesItems { activeSession?.openLink(viewOfLink, in: stack.id) }
        return false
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
    /// `nil` outside of a `<List>`.
    @Entry var fyreSelectedRows: FyreSelectedRows?
    /// The row of a `<List>` around an element, if the user can select it.
    @Entry var fyreRow: FyreNode?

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

/// Which rows of a `<List>` are selected.
enum FyreSelectedRows: Equatable {
    /// The one that the user has chosen last, in a list without a `selection`.
    case link(FyreLinkInList?)
    case values([String])

    @MainActor
    func isOnly(_ row: FyreNode) -> Bool {
        switch self {
        case .link(let link): link == FyreLinkInList(row.linkInRow)
        case .values(let values): values.count == 1 && values.first == row.rowValue
        }
    }
}
