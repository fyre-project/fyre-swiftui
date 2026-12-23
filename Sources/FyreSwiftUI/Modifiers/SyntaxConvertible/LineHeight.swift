import SwiftUI

@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
extension AttributedString.LineHeight: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        let types = ["LineHeight", "AttributedString.LineHeight"]
        switch syntax.memberName(allowingBases: types) {
        case "tight": self = .tight
        case "normal": self = .normal
        case "loose": self = .loose
        case "variable": self = .variable
        default:
            guard let call = syntax.callValue, call.arguments.count == 1,
                  let argument = call.arguments.first, let label = argument.label,
                  let number = CGFloat(syntax: argument.expression), number.isFinite
            else { return nil }
            switch (call.callee.memberName(allowingBases: types), label) {
            case ("multiple", "factor"): self = .multiple(factor: number)
            case ("leading", "increase"): self = .leading(increase: number)
            case ("exact", "points"): self = .exact(points: number)
            default: return nil
            }
        }
    }
}
