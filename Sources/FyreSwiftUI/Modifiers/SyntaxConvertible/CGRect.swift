import SwiftUI

extension CGRect: SyntaxConvertible {
    /// `CGRect(x:y:width:height:)`, also written `.init(...)`.
    public init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax, call.arguments.count == 4,
              call.callee.memberName(allowingBase: "CGRect") == "init" || call.callee.identifierName == "CGRect" else {
            return nil
        }
        let numbers = ["x", "y", "width", "height"].compactMap { label in
            call.argument(named: label).flatMap { CGFloat(syntax: $0.expression) }.flatMap { $0.isFinite ? $0 : nil }
        }
        guard numbers.count == 4 else { return nil }
        self.init(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}
