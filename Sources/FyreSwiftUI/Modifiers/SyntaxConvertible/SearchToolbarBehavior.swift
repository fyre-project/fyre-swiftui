import SwiftUI

extension SearchToolbarBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SearchToolbarBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        #if os(iOS) || os(visionOS)
        case "minimize": self = .minimize
        #endif
        default: return nil
        }
    }
}
