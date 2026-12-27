import SwiftUI
import UniformTypeIdentifiers

#if os(iOS) || os(macOS) || os(visionOS)
/// Gives the page the files and texts on the clipboard, in a `paste` event.
///
/// ## Attributes
/// * `supportedContentTypes` - The types that it takes, such as `[.png, .pdf]`. Without it, everything that a page can get.
struct PasteButton: View {
    let node: FyreNode

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element(for: node)
        let types: [UTType]? = node.syntaxValue(
            for: "supportedContentTypes", expected: "a list of types, such as [.png, .pdf]", session: element?.session
        )
        SwiftUI.PasteButton(supportedContentTypes: types ?? element?.readableTypes ?? []) { providers in
            guard !FyreControlHelpers.isDisabled(node) else { return }
            element?.session.finishTyping(before: node.id)
            element?.receive(providers.map { [$0] }, as: "paste")
        }
    }
}
#endif
