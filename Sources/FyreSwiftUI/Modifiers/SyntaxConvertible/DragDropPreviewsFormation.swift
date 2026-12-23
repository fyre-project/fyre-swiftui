import SwiftUI

#if os(macOS)
@available(macOS 26.0, *)
extension DragDropPreviewsFormation: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "DragDropPreviewsFormation") {
        case "default": self = .default
        case "none": self = .none
        case "pile": self = .pile
        case "list": self = .list
        case "stack": self = .stack
        default: return nil
        }
    }
}
#endif
