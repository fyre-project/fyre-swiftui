import SwiftUI

/// How fast something goes at which time: `.easeIn`, `.circularEaseOut`, `.linear` and the like, their `.inverse`, or
/// `.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0), endControlPoint: UnitPoint(x: 0.4, y: 1))`.
extension UnitCurve: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .member(let base?, "inverse") = syntax, base.identifierName != "UnitCurve" {
            guard let curve = UnitCurve(syntax: base) else { return nil }
            self = curve.inverse
            return
        }
        switch syntax.memberName(allowingBase: "UnitCurve") {
        case "linear": self = .linear
        case "easeIn": self = .easeIn
        case "easeOut": self = .easeOut
        case "easeInOut": self = .easeInOut
        case "circularEaseIn": self = .circularEaseIn
        case "circularEaseOut": self = .circularEaseOut
        case "circularEaseInOut": self = .circularEaseInOut
        default:
            guard let call = syntax.callValue, call.callee.memberName(allowingBase: "UnitCurve") == "bezier", call.arguments.count == 2,
                  let start: UnitPoint = call.argument(named: "startControlPoint"),
                  let end: UnitPoint = call.argument(named: "endControlPoint")
            else { return nil }
            self = .bezier(startControlPoint: start, endControlPoint: end)
        }
    }
}
