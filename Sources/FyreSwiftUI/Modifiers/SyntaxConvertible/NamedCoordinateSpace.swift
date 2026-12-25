import SwiftUI

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension NamedCoordinateSpace: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .call(let call) = syntax, call.callee.memberName(allowingBase: "NamedCoordinateSpace") == "named" {
            guard call.arguments.count == 1,
                  let name = call.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) })
            else { return nil }
            self = .named(name)
            return
        }

        guard let name = syntax.memberName(allowingBase: "NamedCoordinateSpace") else {
            return nil
        }

        switch name {
        case "scrollView": self = .scrollView
        default: return nil
        }
    }
}
