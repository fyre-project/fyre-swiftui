import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// Whether the user can move and hide a tab or a section of tabs, and where:
/// `<Tab style="customizationBehavior(.disabled, for: .sidebar)">`.
enum TabCustomizationBehaviorModifier: @unchecked Sendable {
    case customizationBehavior(TabCustomizationBehavior, for: [AdaptableTabBarPlacement])
}

extension TabCustomizationBehaviorModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "customizationBehavior" }
    static var tagNames: [String] { ["Tab", "TabSection"] }

    init(syntax: ModifierCall) throws {
        let modifier = "TabCustomizationBehaviorModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 4, modifier: modifier)
        let behavior: TabCustomizationBehavior = try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier)
        self = .customizationBehavior(behavior, for: try syntax.tabBarPlacements(modifier: modifier))
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
