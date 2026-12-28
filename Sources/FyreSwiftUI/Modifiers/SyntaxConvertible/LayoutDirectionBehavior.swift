import SwiftUI

extension LayoutDirectionBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let call = syntax.callValue {
            guard call.callee.memberName(allowingBase: "LayoutDirectionBehavior") == "mirrors", call.arguments.count == 1,
                  let direction: LayoutDirection = call.argument(named: "in") else { return nil }
            self = .mirrors(in: direction)
            return
        }
        guard let name = syntax.memberName(allowingBase: "LayoutDirectionBehavior") else {
            return nil
        }

        switch name {
        case "fixed":
            self = .fixed
        case "mirrors":
            self = .mirrors
        default:
            return nil
        }
    }
}
