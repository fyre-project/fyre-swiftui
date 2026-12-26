import SwiftUI

extension ButtonSizing: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ButtonSizing") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        case "fitted":
            self = .fitted
        case "flexible":
            self = .flexible
        default:
            return nil
        }
    }
}
