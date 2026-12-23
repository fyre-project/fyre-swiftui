import SwiftUI

/// Whether a section of the sidebar starts open: `<TabSection style="defaultSectionExpansion(.collapsed)">`,
/// or `.expanded` or `.automatic`. Only on OS 27, and only iOS and visionOS can open or close one.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum DefaultSectionExpansionModifier: Sendable {
    case defaultSectionExpansion(TabSectionExpansion)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension DefaultSectionExpansionModifier: RuntimeViewModifier, FyreElementModifier {
    public static var baseName: String { "defaultSectionExpansion" }
    static var tagNames: [String] { ["TabSection", "Tab"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "DefaultSectionExpansionModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let expansion: TabSectionExpansion = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "expansion", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "expansion")
        }
        self = .defaultSectionExpansion(expansion)
    }

    public func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
