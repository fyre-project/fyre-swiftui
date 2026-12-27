import SwiftUI

#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
extension MenuActionDismissBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "MenuActionDismissBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "enabled": self = .enabled
        #if os(iOS) || os(tvOS) || os(visionOS)
        case "disabled": self = .disabled
        #endif
        default: return nil
        }
    }
}
#endif
