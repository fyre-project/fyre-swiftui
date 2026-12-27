import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// Whether a table column, a tab or a section of tabs is shown until the user chooses otherwise:
/// `<TableColumn style="defaultVisibility(.hidden)">`. A tab can also say where: `defaultVisibility(.hidden, for: .tabBar)`.
enum DefaultVisibilityModifier: @unchecked Sendable {
    case defaultVisibility(Visibility, for: [AdaptableTabBarPlacement])
}

extension DefaultVisibilityModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "defaultVisibility" }
    static var tagNames: [String] { ["TableColumn", "Tab", "TabSection"] }

    init(syntax: ModifierCall) throws {
        let modifier = "DefaultVisibilityModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 4, modifier: modifier)
        let visibility: Visibility = try syntax.parseUnlabeledArgument(at: 0, name: "visibility", modifier: modifier)
        self = .defaultVisibility(visibility, for: try syntax.tabBarPlacements(modifier: modifier))
    }

    func problem(on tagName: String) -> (message: String, hint: String)? {
        guard tagName == "TableColumn", case .defaultVisibility(_, let places) = self, !places.isEmpty else { return nil }
        return ("A <TableColumn> is not in a tab bar or a sidebar.", "Take out 'for'.")
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
