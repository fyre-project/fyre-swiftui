import SwiftUI

extension TabPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "TabPlacement") {
        case "automatic": self = .automatic
        case "pinned": self = .pinned
        case "sidebarOnly": self = .sidebarOnly
        default: return nil
        }
    }
}
