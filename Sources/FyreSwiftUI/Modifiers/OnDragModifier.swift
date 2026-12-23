import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// Lets people drag an element. A page writes `onDrag("item-1", preview: :dragPreview)`, and what they drag is the same as
/// with `draggable`: a text, an address or a picture.
public enum OnDragModifier: @unchecked Sendable {
    case onDrag(payload: FyreTransferPayload, preview: ViewReference?)
}

extension OnDragModifier: RuntimeViewModifier {
    public static var baseName: String { "onDrag" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnDragModifier"
        try syntax.validateArguments(allowedLabels: ["preview"], maxUnlabeled: 1, modifier: modifier)
        self = .onDrag(
            payload: try syntax.payload(modifier: modifier),
            preview: try syntax.parseOptionalArgument(named: "preview", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onDrag(let payload, let preview):
            DraggableModifierBody(
                modifier: .draggable(payload: payload, preview: preview), usesItemProvider: true, content: content
            )
        }
    }
}
#endif
