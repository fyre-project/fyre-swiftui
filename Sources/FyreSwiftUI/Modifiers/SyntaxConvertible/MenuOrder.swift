import SwiftUI

#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
extension MenuOrder: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "MenuOrder") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        #if os(iOS) || os(visionOS)
        case "priority": self = .priority
        #endif
        case "fixed": self = .fixed
        default: return nil
        }
    }
}
#endif
