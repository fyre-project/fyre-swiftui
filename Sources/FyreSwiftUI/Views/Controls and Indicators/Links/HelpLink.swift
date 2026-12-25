#if os(macOS)
import SwiftUI

/// The button that opens help, as SwiftUI's `HelpLink`.
///
/// ## Attributes
/// * `destination` - The website to open outside of the app, as with a `<Link>`. The address can be relative to the page.
/// * `anchor` / `book` - A place in the help book of the app, and the book.
struct HelpLink: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.openURL) private var openURL

    var body: some View {
        let session = session ?? fyreContext.session
        let destination = node.attributeValue(for: "destination")
        let anchor = node.attributeValue(for: "anchor")
        let book = node.attributeValue(for: "book")
        if destination == nil, let anchor {
            if let book {
                SwiftUI.HelpLink(anchor: anchor, book: book)
            } else {
                SwiftUI.HelpLink(anchor: anchor)
            }
        } else {
            let url = address(in: session, hasBookPlace: anchor != nil || book != nil)
            // SwiftUI's `HelpLink(destination:)` is not used, so that the app decides how an address opens.
            SwiftUI.HelpLink {
                if let url { openURL(url) }
            }
            .disabled(url == nil)
        }
    }

    private func address(in session: FyreTabSession?, hasBookPlace: Bool) -> URL? {
        guard node.attributeValue(for: "destination")?.contains(where: { !$0.isWhitespace }) == true else {
            report(
                "A <HelpLink> without an address or an anchor does nothing.",
                hint: "Say what it opens with 'destination', or with 'anchor' for the help book of the app.",
                session: session
            )
            return nil
        }
        if hasBookPlace {
            report(
                "A <HelpLink> takes 'destination' or 'anchor', not both. The address counts.",
                hint: "Remove 'anchor' and 'book', or 'destination'.",
                session: session
            )
        }
        let page = FyreControlHelpers.pageURL(of: node, in: session)
        return node.safeURL(for: "destination", relativeTo: page, context: .link, session: session)
    }

    private func report(_ message: String, hint: String, session: FyreTabSession?) {
        FyreDiagnostics.emit(
            code: .attr001,
            message: message,
            hint: hint,
            node: node,
            session: session,
            dedupeKey: "help-link:\(node.id):\(message)",
            deferSessionRecord: true
        )
    }
}
#endif
