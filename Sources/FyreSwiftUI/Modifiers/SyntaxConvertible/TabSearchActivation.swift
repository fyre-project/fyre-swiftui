#if os(iOS) || os(macOS)
import SwiftUI

extension TabSearchActivation: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "TabSearchActivation") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        default: return nil
        }
    }
}
#endif
