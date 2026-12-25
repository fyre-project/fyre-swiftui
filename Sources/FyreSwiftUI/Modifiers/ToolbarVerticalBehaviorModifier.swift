import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// Whether bars may stand at the side, as on a folding iPhone: `style="toolbarVerticalBehavior(.disabled)"` or
/// `.automatic`.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum ToolbarVerticalBehaviorModifier: Sendable {
    case toolbarVerticalBehavior(ToolbarVerticalBehavior)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ToolbarVerticalBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarVerticalBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarVerticalBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .toolbarVerticalBehavior(try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarVerticalBehavior(let behavior):
            content.toolbarVerticalBehavior(behavior)
        }
    }
}
#endif
