import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// Gives the page the files and texts on the clipboard, in a `paste` event.
struct PasteButton: View {
    let node: FyreNode

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element(for: node)
        SwiftUI.PasteButton(supportedContentTypes: element?.readableTypes ?? []) { providers in
            guard !FyreControlHelpers.isDisabled(node) else { return }
            element?.session.finishTyping(before: node.id)
            element?.receive(providers.map { [$0] }, as: "paste")
        }
    }
}
#endif
