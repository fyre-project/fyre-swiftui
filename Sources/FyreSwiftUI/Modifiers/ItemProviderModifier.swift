import SwiftUI

/// Lets people drag a row of a list. A page writes `itemProvider("item-1")`, and what they drag is a text, an address or a
/// picture, as with `draggable`.
enum ItemProviderModifier: Sendable {
    case itemProvider(FyreTransferPayload?)

    /// What the list around the row asks for. `page` is the one around the row.
    @MainActor
    func action(in page: FyreRenderContext) -> (() -> NSItemProvider?)? {
        guard case .itemProvider(let payload?) = self else { return nil }
        return { payload.itemProvider(in: page) }
    }
}

extension ItemProviderModifier: RuntimeViewModifier {
    static var baseName: String { "itemProvider" }

    init(syntax: ModifierCall) throws {
        let modifier = "ItemProviderModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        let isOff = syntax.unlabeledArgument(at: 0)?.expression.isNil == true
        self = .itemProvider(isOff ? nil : try syntax.payload(modifier: modifier))
    }

    func body(content: Content) -> some View {
        ItemProviderBody(modifier: self, content: content)
    }
}

private struct ItemProviderBody<Content: View>: View {
    let modifier: ItemProviderModifier
    let content: Content

    @Environment(\.fyreContext) private var page

    var body: some View { content.itemProvider(modifier.action(in: page)) }
}

#if os(iOS) || os(macOS) || os(visionOS)
extension ItemProviderModifier: FyreElementModifier {
    static var tagNames: [String] { ["TableRow"] }
}
#endif
