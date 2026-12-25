import SwiftUI
import Foundation

extension LocalizedStringKey: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let value = String(syntax: syntax) else { return nil }
        self.init(value)
    }
}

extension LocalizedStringResource: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let value = String(syntax: syntax) else { return nil }
        self.init(stringLiteral: value)
    }
}
