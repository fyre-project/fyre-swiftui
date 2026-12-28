import SwiftUI
import FyreBridge
@testable import FyreSwiftUI

/// The kit has links whose page comes in place, and links with two names for an address. SwiftUI has neither, but an app can add them.
struct LinkInPlace: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    var body: some View {
        SwiftUI.Button(node.textContent) { page.activate(node.id) }
    }
}

extension FyreElementRegistry {
    /// The elements of SwiftUI, and `<HyperlinkButton NavigateUri="…">` and `<Anchor to="…" href="…">` of other toolkits.
    @MainActor
    static func withLinkInPlace() -> FyreElementRegistry {
        let registry = FyreElementRegistry.standard()
        registry.registerView("HyperlinkButton", descriptor: FyreElementDescriptor(linkAttributes: ["NavigateUri"])) { LinkInPlace(node: $0) }
        let anchor = FyreElementDescriptor(linkAttributes: ["to", "href"], linkOpens: .inBrowser)
        registry.registerView("Anchor", descriptor: anchor) { LinkInPlace(node: $0) }
        return registry
    }
}
