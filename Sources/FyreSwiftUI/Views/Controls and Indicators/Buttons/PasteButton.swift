import SwiftUI
import UniformTypeIdentifiers

#if os(iOS) || os(macOS) || os(visionOS)
/// Gives the page the files and texts on the clipboard, in a `paste` event.
///
/// ## Attributes
/// * `supportedContentTypes` - The types that it takes, such as `png,pdf`. Without it, everything that a page can get.
struct PasteButton: View {
    let node: FyreNode

    private let target = FyreTransferTarget()

    static func types(of node: FyreNode, session: FyreTabSession?) -> [UTType]? {
        node.attributeValue(
            for: "supportedContentTypes", expected: "types such as png,pdf, or com.example.recipe", wordsOfSomeSystems: ["markdown"],
            session: session
        ) { text in
            let words = text.words, types = words.compactMap { $0.contains(".") ? UTType($0) : UTType(syntax: .member(name: $0)) }
            return types.count == words.count ? types : nil
        }
    }

    var body: some View {
        let element = target.element(for: node)
        let types = Self.types(of: node, session: element?.session)
        SwiftUI.PasteButton(supportedContentTypes: types ?? element?.readableTypes ?? []) { providers in
            guard !FyreControlHelpers.isDisabled(node) else { return }
            element?.session.finishTyping(before: node.id)
            element?.receive(providers.map { [$0] }, as: "paste")
        }
    }
}
#endif
