import SwiftUI

extension SwiftUI.SearchPresentationToolbarBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SearchPresentationToolbarBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "avoidHidingContent": self = .avoidHidingContent
        default: return nil
        }
    }
}
