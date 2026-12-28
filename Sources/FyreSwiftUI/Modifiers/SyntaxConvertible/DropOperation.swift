import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
extension DropOperation: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "DropOperation") {
        case "cancel": self = .cancel
        case "forbidden": self = .forbidden
        case "copy": self = .copy
        case "move": self = .move
        #if os(macOS)
        case "alias": self = .alias
        case "delete": self = .delete
        #endif
        default: return nil
        }
    }
}
#endif
