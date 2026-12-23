import SwiftUI

// Apple Watch has no keys.
#if !os(watchOS)
extension KeyEquivalent: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        // Handle single-character string literal like "s" or "a", or a digit
        if let value = String(syntax: syntax),
           value.count == 1,
           let firstChar = value.first {
            self.init(firstChar)
            return
        }

        // Handle member access like .return, .escape, .delete, etc.
        if let name = syntax.memberName(allowingBase: "KeyEquivalent") {
            switch name {
            case "return":
                self = .return
            case "tab":
                self = .tab
            case "space":
                self = .space
            case "clear":
                self = .clear
            case "delete":
                self = .delete
            case "deleteForward":
                self = .deleteForward
            case "upArrow":
                self = .upArrow
            case "downArrow":
                self = .downArrow
            case "leftArrow":
                self = .leftArrow
            case "rightArrow":
                self = .rightArrow
            case "pageUp":
                self = .pageUp
            case "pageDown":
                self = .pageDown
            case "home":
                self = .home
            case "end":
                self = .end
            case "escape":
                self = .escape
            default:
                return nil
            }
            return
        }

        return nil
    }
}
#endif
