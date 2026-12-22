import SwiftUI

#if os(iOS) || os(macOS)

/// Whether a toolbar item has the glass background that it shares with its neighbours:
/// `<ToolbarItem style="sharedBackgroundVisibility(.hidden)">`.
@available(iOS 26.0, macOS 26.0, *)
public enum SharedBackgroundVisibilityModifier: Sendable {
    case sharedBackgroundVisibility(Visibility)
}

@available(iOS 26.0, macOS 26.0, *)
extension SharedBackgroundVisibilityModifier: RuntimeViewModifier, FyreElementModifier {
    public static var baseName: String { "sharedBackgroundVisibility" }
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "SharedBackgroundVisibilityModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let visibility: Visibility = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "visibility", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "visibility")
        }
        self = .sharedBackgroundVisibility(visibility)
    }

    public func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
