import SwiftUI

#if compiler(>=6.4.4)
/// Whether a container shows the toolbar of its views in a bar of its own:
/// `style="toolbarContainerBehavior(.local)"` or `.automatic`. `.local` is only on iOS.
@available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *)
public enum ToolbarContainerBehaviorModifier: Sendable {
    case toolbarContainerBehavior(ToolbarContainerBehavior)
}

@available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *)
extension ToolbarContainerBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarContainerBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarContainerBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .toolbarContainerBehavior(try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarContainerBehavior(let behavior):
            content.toolbarContainerBehavior(behavior)
        }
    }
}
#endif
