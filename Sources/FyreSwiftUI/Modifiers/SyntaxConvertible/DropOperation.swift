import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
extension DropOperation: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "DropOperation") {
        case "cancel": self = .cancel
        case "forbidden": self = .forbidden
        case "copy": self = .copy
        case "move": self = .move
        default: return nil
        }
    }
}
#endif
