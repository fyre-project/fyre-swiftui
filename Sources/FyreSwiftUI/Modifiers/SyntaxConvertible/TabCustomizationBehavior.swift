import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
extension TabCustomizationBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "TabCustomizationBehavior") {
        case "automatic": self = .automatic
        #if !os(macOS)
        case "reorderable": self = .reorderable
        case "disabled": self = .disabled
        #endif
        default: return nil
        }
    }
}
#endif
