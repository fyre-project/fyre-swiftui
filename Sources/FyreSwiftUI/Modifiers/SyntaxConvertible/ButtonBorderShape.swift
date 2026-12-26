import SwiftUI

extension ButtonBorderShape: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // `.roundedRectangle(radius: 4)`
        if case .call(let call) = syntax, call.callee.memberName(allowingBase: "ButtonBorderShape") == "roundedRectangle",
           call.arguments.map(\.label) == ["radius"], let argument = call.arguments.first,
           let radius = CGFloat(nonNegativeFiniteSyntax: argument.expression) {
            self = .roundedRectangle(radius: radius)
            return
        }
        guard let name = syntax.memberName(allowingBase: "ButtonBorderShape") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "capsule": self = .capsule
        case "roundedRectangle": self = .roundedRectangle
        case "circle": self = .circle
        default: return nil
        }
    }
}
