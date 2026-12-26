import SwiftUI

extension ContentMarginPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ContentMarginPlacement") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "scrollContent": self = .scrollContent
        case "scrollIndicators": self = .scrollIndicators
        default: return nil
        }
    }
}
