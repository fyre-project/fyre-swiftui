import SwiftUI

/// Lets people drag a row of a list. A page writes `itemProvider("item-1")`, and what they drag is a text, an address or a
/// picture, as with `draggable`.
public enum ItemProviderModifier: Sendable {
    case itemProvider(FyreTransferPayload?)

    /// What the list around the row asks for.
    var action: (() -> NSItemProvider?)? {
        guard case .itemProvider(let payload?) = self else { return nil }
        return { payload.itemProvider }
    }
}

extension ItemProviderModifier: RuntimeViewModifier {
    public static var baseName: String { "itemProvider" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ItemProviderModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        let isOff = syntax.unlabeledArgument(at: 0)?.expression.isNil == true
        self = .itemProvider(isOff ? nil : try syntax.payload(modifier: modifier))
    }

    public func body(content: Content) -> some View {
        content.itemProvider(action)
    }
}
