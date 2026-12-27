import Foundation

extension Date: SyntaxConvertible {
    /// Reads `Date("2026-12-26T18:30", strategy: .iso8601)`, or the text alone, as an attribute has it.
    init?(syntax: ModifierExpr) {
        var text = String?.none
        if case .string(let date, _) = syntax {
            text = date
        } else if let call = syntax.callValue, call.callee.isMember("Date"), call.arguments.count == 2,
                  call.argument(named: "strategy")?.expression.isMember("iso8601") == true,
                  case .string(let date, _) = call.unlabeledArgument(at: 0)?.expression {
            text = date
        }
        guard let date = text.flatMap({ FyreDates(in: .current).read($0) }) else { return nil }
        self = date
    }
}
