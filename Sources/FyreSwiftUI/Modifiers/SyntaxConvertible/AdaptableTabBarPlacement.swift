import SwiftUI

extension AdaptableTabBarPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "AdaptableTabBarPlacement") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        #if !os(macOS) && !os(tvOS) && !os(watchOS)
        case "sidebar": self = .sidebar
        #endif
        case "tabBar": self = .tabBar
        default: return nil
        }
    }
}

extension ModifierCall {
    /// The places that `for:` names after the first argument. As in SwiftUI, there can be any number of them.
    func tabBarPlacements(modifier: String) throws -> [AdaptableTabBarPlacement] {
        try arguments.dropFirst().enumerated().map { index, argument in
            guard argument.label == (index == 0 ? "for" : nil),
                  let placement = AdaptableTabBarPlacement(syntax: argument.expression)
            else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "for", reason: "expected .automatic, .tabBar or .sidebar"
                )
            }
            return placement
        }
    }
}
