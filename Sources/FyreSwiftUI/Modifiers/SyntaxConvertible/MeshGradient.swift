import SwiftUI

extension SIMD2: SyntaxConvertible where Scalar == Float {
    /// Parses `[0.5, 1]`, `SIMD2(0.5, 1)` or `.init(0.5, 1)`.
    public init?(syntax: ModifierExpr) {
        let values: [ModifierExpr]
        switch syntax {
        case .array(let elements):
            values = elements
        case .call(let call) where call.isInitializerCall(for: "SIMD2") && call.arguments.allSatisfy { $0.label == nil }:
            values = call.arguments.map(\.expression)
        default:
            return nil
        }
        guard values.count == 2,
              let x = CGFloat(finiteSyntax: values[0]),
              let y = CGFloat(finiteSyntax: values[1]) else {
            return nil
        }
        self.init(Float(x), Float(y))
    }
}

extension MeshGradient.BezierPoint: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              call.isInitializerCall(for: ["MeshGradient.BezierPoint", "BezierPoint"]),
              call.arguments.count == 5 else {
            return nil
        }
        func point(_ name: String) -> SIMD2<Float>? {
            call.argument(named: name).flatMap { SIMD2(syntax: $0.expression) }
        }
        guard let position = point("position"),
              let leading = point("leadingControlPoint"),
              let top = point("topControlPoint"),
              let trailing = point("trailingControlPoint"),
              let bottom = point("bottomControlPoint") else {
            return nil
        }
        self.init(
            position: position,
            leadingControlPoint: leading,
            topControlPoint: top,
            trailingControlPoint: trailing,
            bottomControlPoint: bottom
        )
    }
}
