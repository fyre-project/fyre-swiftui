import SwiftUI

/// Whether the content moves along when a bar gets smaller:
/// `toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)`, or `.enabled` or `.automatic`.
/// All but `.automatic` are only on iOS.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ToolbarMinimizationSafeAreaAdjustmentModifier: @unchecked Sendable {
    case toolbarMinimizationSafeAreaAdjustment(ToolbarMinimizationSafeAreaAdjustment, bar: ToolbarPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationSafeAreaAdjustmentModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarMinimizationSafeAreaAdjustment" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarMinimizationSafeAreaAdjustmentModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: modifier)
        let value: ToolbarMinimizationSafeAreaAdjustment = try syntax.parseUnlabeledArgument(at: 0, name: "adjustment", modifier: modifier)
        guard let bar: ToolbarPlacement = try syntax.parseOptionalArgument(named: "for", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "for")
        }
        self = .toolbarMinimizationSafeAreaAdjustment(value, bar: bar)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarMinimizationSafeAreaAdjustment(let value, let bar):
            content.toolbarMinimizationSafeAreaAdjustment(value, for: bar)
        }
    }
}
