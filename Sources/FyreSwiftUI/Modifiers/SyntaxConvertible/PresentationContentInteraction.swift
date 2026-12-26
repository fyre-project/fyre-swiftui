import SwiftUI

extension PresentationContentInteraction: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "PresentationContentInteraction") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "resizes": self = .resizes
        case "scrolls": self = .scrolls
        default: return nil
        }
    }
}
