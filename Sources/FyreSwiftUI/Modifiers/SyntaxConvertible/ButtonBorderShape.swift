import SwiftUI

extension ButtonBorderShape: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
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
        case "circle": if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
            self = .circle
        } else {
            return nil
        }
        default: return nil
        }
    }
}
