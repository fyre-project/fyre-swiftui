import SwiftUI

extension Text.Scale: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "Text.Scale") else {
            return nil
        }

        switch name {
        case "default":
            self = .default
        case "secondary":
            self = .secondary
        default:
            return nil
        }
    }
}
