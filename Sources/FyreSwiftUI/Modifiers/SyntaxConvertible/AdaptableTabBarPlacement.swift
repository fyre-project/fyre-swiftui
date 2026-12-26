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
