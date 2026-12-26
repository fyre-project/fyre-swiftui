#if os(macOS)
import SwiftUI

/// The button that opens help, as SwiftUI's `HelpLink`.
///
/// The page hears a press as a `click`, except for one with `anchor`. Without an address, the page shows the help itself.
///
/// ## Attributes
/// * `destination` - The website to open outside of the app, as with a `<Link>`. The address can be relative to the page.
/// * `anchor` / `book` - A place in the help book of the app, and the book.
struct HelpLink: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let session = session ?? fyreContext.session
        let hasAddress = node.attributeValue(for: "destination")?.contains { !$0.isWhitespace } == true
        let anchor = node.attributeValue(for: "anchor")
        let book = node.attributeValue(for: "book")
        if let anchor, !hasAddress {
            if let book {
                SwiftUI.HelpLink(anchor: anchor, book: book)
            } else {
                SwiftUI.HelpLink(anchor: anchor)
            }
        } else {
            let _ = check(hasAddress: hasAddress, hasAnchor: anchor != nil, hasBook: book != nil, session: session)
            SwiftUI.HelpLink {
                FyreControlHelpers.activate(node, session: session, fyreContext: fyreContext, isFrozenSnapshot: isFrozenSnapshot)
            }
        }
    }

    private func check(hasAddress: Bool, hasAnchor: Bool, hasBook: Bool, session: FyreTabSession?) {
        if hasAddress, hasAnchor || hasBook {
            report(
                "A <HelpLink> takes 'destination' or 'anchor', not both. The address counts.",
                hint: "Remove 'anchor' and 'book', or 'destination'.",
                session: session
            )
        } else if hasBook {
            report("A <HelpLink> takes 'book' only with 'anchor'.", hint: "Say the place in the book with 'anchor'.", session: session)
        }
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
