import SwiftUI

extension TabBarMinimizeBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "TabBarMinimizeBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        #if os(iOS)
        case "onScrollDown": self = .onScrollDown
        case "onScrollUp": self = .onScrollUp
        case "never": self = .never
        #endif
        default: return nil
        }
    }
}
