import SwiftUI

#if os(iOS) || os(visionOS)

/// More items for the menu of the toolbar that holds what does not fit: `toolbarOverflowMenu(content: :more)`.
@available(iOS 27.0, visionOS 27.0, *)
public enum ToolbarOverflowMenuModifier: Sendable {
    case toolbarOverflowMenu(content: ViewReference)
}

@available(iOS 27.0, visionOS 27.0, *)
extension ToolbarOverflowMenuModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarOverflowMenu" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarOverflowMenuModifier"
        try syntax.validateArguments(allowedLabels: ["content"], maxUnlabeled: 0, modifier: modifier)
        self = .toolbarOverflowMenu(content: try syntax.slot("content", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarOverflowMenu(let slot):
            content.modifier(FyreSlotModifier(slot: slot) { content, shown in
                AnyView(content.toolbarOverflowMenu { shown.fyreItemEnvironment() })
            })
        }
    }
}
#endif
