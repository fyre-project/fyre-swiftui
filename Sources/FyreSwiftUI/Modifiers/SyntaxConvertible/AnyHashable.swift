import SwiftUI

extension AnyHashable: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        // A text also reads the others, and a Bool reads 1 and 0. So they come last.
        if let int = Int(syntax: syntax) {
            self = AnyHashable(int)
        } else if let double = Double(finiteSyntax: syntax) {
            self = AnyHashable(double)
        } else if let bool = Bool(syntax: syntax) {
            self = AnyHashable(bool)
        } else if let string = String(syntax: syntax) {
            self = AnyHashable(string)
        } else {
            return nil
        }
    }
}
