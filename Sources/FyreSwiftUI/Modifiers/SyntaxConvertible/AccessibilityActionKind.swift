import SwiftUI

/// `.default`, `.escape` and the like, or the same as a text.
extension SwiftUI.AccessibilityActionKind: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "AccessibilityActionKind") ?? String(syntax: syntax) {
        case "default": self = .default
        case "escape": self = .escape
        #if os(macOS)
        case "delete": self = .delete
        case "showMenu": self = .showMenu
        #else
        case "magicTap": self = .magicTap
        #endif
        default: return nil
        }
    }
}
