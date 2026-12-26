import SwiftUI

extension SymbolColorRenderingMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SymbolColorRenderingMode") else {
            return nil
        }

        switch name {
        case "flat": self = .flat
        case "gradient": self = .gradient
        default: return nil
        }
    }
}
