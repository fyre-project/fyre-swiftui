import SwiftUI

extension MaterialActiveAppearance: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "MaterialActiveAppearance") else {
            return nil
        }

        switch name {
        #if os(macOS)
        case "inactive": self = .inactive
        #endif
        case "active": self = .active
        case "automatic": self = .automatic
        case "matchWindow": self = .matchWindow
        default: return nil
        }
    }
}
