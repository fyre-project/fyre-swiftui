//
//  Link.swift
//  FyreSwiftUI
//

import SwiftUI

/// Opens a website in the browser of the system, or a mail address or a phone number in its app.
///
/// `<NavigationLink>` is the link that stays in the app.
///
/// ## Attributes
/// * `destination` / `href` - Where the link leads. The address can be relative to the page.
struct Link: View {
    let node: FyreNode
    let session: FyreTabSession?

    var body: some View {
        if let url = node.linkURL(relativeTo: FyreControlHelpers.pageURL(of: node, in: session), session: session) {
            SwiftUI.Link(destination: url) {
                node.childrenViews()
            }
            .disabled(FyreControlHelpers.isDisabled(node))
            .modifier(PageLinks(node: node, session: session))
        } else {
            node.childrenViews()
        }
    }
}
