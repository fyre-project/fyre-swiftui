import SwiftUI
import FyreBridge
@testable import FyreSwiftUI

/// The kit has links whose page comes in place. SwiftUI has none, but an app can add one.
struct LinkInPlace: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    var body: some View {
        SwiftUI.Button(node.textContent) { page.activate(node.id) }
    }
}

extension FyreElementRegistry {
    /// The elements of SwiftUI, and `<HyperlinkButton NavigateUri="…">` of another toolkit.
    @MainActor
    static func withLinkInPlace() -> FyreElementRegistry {
        let registry = FyreElementRegistry.standard()
        registry.registerView("HyperlinkButton", descriptor: FyreElementDescriptor(linkAttributes: ["NavigateUri"])) { LinkInPlace(node: $0) }
        return registry
    }
}
