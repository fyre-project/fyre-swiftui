import SwiftUI

#if os(iOS) && !targetEnvironment(macCatalyst)

/// What a connected display shows while the view is on the screen of the device: `sceneAccessory(content: :display)`.
@available(iOS 27.0, *)
public enum SceneAccessoryModifier: Sendable {
    case sceneAccessory(content: ViewReference)
}

@available(iOS 27.0, *)
extension SceneAccessoryModifier: RuntimeViewModifier {
    public static var baseName: String { "sceneAccessory" }

    public init(syntax: ModifierCall) throws {
        let modifier = "SceneAccessoryModifier"
        try syntax.validateArguments(allowedLabels: ["content"], maxUnlabeled: 0, modifier: modifier)
        self = .sceneAccessory(content: try syntax.slot("content", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .sceneAccessory(let slot):
            content.modifier(FyreSlotModifier(slot: slot) { content, shown in
                AnyView(content.sceneAccessory {
                    ExternalNonInteractiveAccessory { shown }
                })
            })
        }
    }
}
#endif
