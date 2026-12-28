//
//  Link.swift
//  FyreSwiftUI
//

import SwiftUI

/// Opens a website in the browser of the system, or a mail address or a phone number in its app.
///
/// `<NavigationLink>` is the link that stays in the app. The page hears a tap on both of them as a `click`, and a script can stop it.
///
/// ## Attributes
/// * `destination` / `href` - Where the link leads. The address can be relative to the page.
struct Link: View {
    let node: FyreNode
    let session: FyreTabSession?
    let isFrozen: Bool

    var body: some View {
        let _ = node.reportUnknown("href", instead: "destination", session: session)
        SwiftUI.Link(destination: node.linkURL(relativeTo: FyreControlHelpers.pageURL(of: node, in: session))) {
            node.childrenViews()
        }
        .disabled(FyreControlHelpers.isDisabled(node))
        .environment(\.openURL, OpenURLAction { _ in
            FyreControlHelpers.activate(node, session: session, isFrozenSnapshot: isFrozen)
            return .handled
        })
    }
}
