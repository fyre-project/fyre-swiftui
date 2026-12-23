import SwiftUI

/// When a bar that got smaller comes back: `toolbarMinimizationRestoration(.atScrollEdge, for: .navigationBar)`,
/// or `.automatic`. `.atScrollEdge` is only on iOS.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ToolbarMinimizationRestorationModifier: @unchecked Sendable {
    case toolbarMinimizationRestoration(ToolbarMinimizationRestoration, bar: ToolbarPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationRestorationModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarMinimizationRestoration" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarMinimizationRestorationModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: modifier)
        let value: ToolbarMinimizationRestoration = try syntax.parseUnlabeledArgument(at: 0, name: "restoration", modifier: modifier)
        guard let bar: ToolbarPlacement = try syntax.parseOptionalArgument(named: "for", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "for")
        }
        self = .toolbarMinimizationRestoration(value, bar: bar)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarMinimizationRestoration(let value, let bar):
            content.toolbarMinimizationRestoration(value, for: bar)
        }
    }
}
