import SwiftUI

/// Where a tab or a section of tabs can be: `<Tab style="tabPlacement(.pinned)">`.
enum TabPlacementModifier: @unchecked Sendable {
    case tabPlacement(TabPlacement)
}

extension TabPlacementModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "tabPlacement" }
    static var tagNames: [String] { ["Tab", "TabSection"] }

    init(syntax: ModifierCall) throws {
        let modifier = "TabPlacementModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .tabPlacement(try syntax.parseUnlabeledArgument(at: 0, name: "placement", modifier: modifier))
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
