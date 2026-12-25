import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// What a vertical bar keeps when it has no room for everything:
/// `style="toolbarVerticalCompressionBehavior(.prefersTabBar)"`, or `.prefersToolbarItems` or `.automatic`.
/// All but `.automatic` are only on iOS.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum ToolbarVerticalCompressionBehaviorModifier: Sendable {
    case toolbarVerticalCompressionBehavior(ToolbarVerticalCompressionBehavior)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ToolbarVerticalCompressionBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarVerticalCompressionBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarVerticalCompressionBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .toolbarVerticalCompressionBehavior(
            try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarVerticalCompressionBehavior(let behavior):
            content.toolbarVerticalCompressionBehavior(behavior)
        }
    }
}
#endif
