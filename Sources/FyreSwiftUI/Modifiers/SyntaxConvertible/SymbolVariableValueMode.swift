import SwiftUI

extension SymbolVariableValueMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SymbolVariableValueMode") else {
            return nil
        }

        switch name {
        case "color": self = .color
        case "draw": self = .draw
        default: return nil
        }
    }
}
