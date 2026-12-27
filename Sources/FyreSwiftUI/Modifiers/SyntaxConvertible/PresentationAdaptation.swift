import SwiftUI

extension PresentationAdaptation: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "PresentationAdaptation") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "none": self = .none
        case "popover": self = .popover
        case "sheet": self = .sheet
        case "fullScreenCover": self = .fullScreenCover
        default: return nil
        }
    }
}
