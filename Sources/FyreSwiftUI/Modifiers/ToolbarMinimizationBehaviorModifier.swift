import SwiftUI

/// When a bar gets smaller: `style="toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)"`,
/// or `.onScrollUp`, `.never` or `.automatic`. All but `.automatic` are only on iOS.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ToolbarMinimizationBehaviorModifier: @unchecked Sendable {
    case toolbarMinimizationBehavior(ToolbarMinimizationBehavior, bar: ToolbarPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarMinimizationBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarMinimizationBehaviorModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: modifier)
        let value: ToolbarMinimizationBehavior = try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier)
        guard let bar: ToolbarPlacement = try syntax.parseOptionalArgument(named: "for", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "for")
        }
        self = .toolbarMinimizationBehavior(value, bar: bar)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarMinimizationBehavior(let value, let bar):
            content.toolbarMinimizationBehavior(value, for: bar)
        }
    }
}
