import SwiftUI

extension ScrollBounceBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ScrollBounceBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "always": self = .always
        case "basedOnSize": self = .basedOnSize
        default: return nil
        }
    }
}
