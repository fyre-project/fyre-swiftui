import SwiftUI

/// A radius, `.fixed(8)`, `.concentric` or `.concentric(minimum: 8)`.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
extension Edge.Corner.Style: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let radius = CGFloat(nonNegativeFiniteSyntax: syntax) {
            self = .fixed(radius)
            return
        }
        if syntax.memberName(allowingBase: "Edge.Corner.Style") == "concentric" {
            self = .concentric
            return
        }
        guard case .call(let call) = syntax, call.arguments.count == 1, let argument = call.arguments.first else { return nil }
        switch (call.callee.memberName(allowingBase: "Edge.Corner.Style") ?? call.callee.identifierName, argument.label) {
        case ("fixed", nil):
            guard let radius = CGFloat(nonNegativeFiniteSyntax: argument.expression) else { return nil }
            self = .fixed(radius)
        case ("concentric", "minimum"):
            guard let minimum = Edge.Corner.Style(syntax: argument.expression) else { return nil }
            self = .concentric(minimum: minimum)
        default:
            return nil
        }
    }
}
