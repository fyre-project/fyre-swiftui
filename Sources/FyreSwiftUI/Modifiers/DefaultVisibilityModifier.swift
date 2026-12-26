import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// Whether a table column is shown until the user chooses otherwise: `<TableColumn style="defaultVisibility(.hidden)">`.
enum DefaultVisibilityModifier: Sendable {
    case defaultVisibility(Visibility)
}

extension DefaultVisibilityModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "defaultVisibility" }
    static var tagNames: [String] { ["TableColumn"] }

    init(syntax: ModifierCall) throws {
        let modifier = "DefaultVisibilityModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let visibility: Visibility = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "visibility", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "visibility")
        }
        self = .defaultVisibility(visibility)
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
