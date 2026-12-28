#if os(iOS) || os(macOS)
import SwiftUI

extension TabSearchActivation: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "TabSearchActivation") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "searchTabSelection": self = .searchTabSelection
        default: return nil
        }
    }
}
#endif
