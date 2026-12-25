import SwiftUI

/// Where the tabs of an adaptable tab view are at first: `<TabView style="defaultTabBarPlacement(.sidebar)">`.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
enum DefaultTabBarPlacementModifier: @unchecked Sendable {
    case defaultTabBarPlacement(AdaptableTabBarPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension DefaultTabBarPlacementModifier: RuntimeViewModifier {
    static var baseName: String { "defaultTabBarPlacement" }

    init(syntax: ModifierCall) throws {
        let modifier = "DefaultTabBarPlacementModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .defaultTabBarPlacement(try syntax.parseUnlabeledArgument(at: 0, name: "placement", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .defaultTabBarPlacement(let value):
            content.defaultTabBarPlacement(value)
        }
    }
}
