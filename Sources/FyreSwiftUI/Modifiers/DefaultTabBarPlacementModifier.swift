import SwiftUI

/// Where the tabs of an adaptable tab view are at first: `<TabView style="defaultTabBarPlacement(.sidebar)">`.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum DefaultTabBarPlacementModifier: @unchecked Sendable {
    case defaultTabBarPlacement(AdaptableTabBarPlacement)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension DefaultTabBarPlacementModifier: RuntimeViewModifier {
    public static var baseName: String { "defaultTabBarPlacement" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DefaultTabBarPlacementModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .defaultTabBarPlacement(try syntax.parseUnlabeledArgument(at: 0, name: "placement", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .defaultTabBarPlacement(let value):
            content.defaultTabBarPlacement(value)
        }
    }
}
