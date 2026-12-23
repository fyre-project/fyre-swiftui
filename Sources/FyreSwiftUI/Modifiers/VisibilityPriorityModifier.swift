import SwiftUI

/// Which toolbar items stay when there is no room for all of them:
/// `<ToolbarItem style="visibilityPriority(.high)">`, or `.low` or `.automatic`.
/// `.high` and `.low` are only on iOS and macOS.
@available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum VisibilityPriorityModifier: Sendable {
    case visibilityPriority(ToolbarItemVisibilityPriority)
}

@available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension VisibilityPriorityModifier: RuntimeViewModifier, FyreElementModifier {
    public static var baseName: String { "visibilityPriority" }
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "VisibilityPriorityModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let priority: ToolbarItemVisibilityPriority = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "priority", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "priority")
        }
        self = .visibilityPriority(priority)
    }

    public func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
