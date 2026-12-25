import SwiftUI

extension ContentMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ContentMode") else {
            return nil
        }

        switch name {
        case "fill":
            self = .fill
        case "fit":
            self = .fit
        default:
            return nil
        }
    }
}
