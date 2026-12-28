import SwiftUI

extension Gradient: SyntaxConvertible {
    /// Parses `Gradient(colors: [.red, .blue])` or `.init(stops: [.init(color: .red, location: 0)])`.
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax,
              call.isInitializerCall(for: "Gradient"),
              call.arguments.count == 1 else {
            return nil
        }
        if let colors = call.argument(named: "colors").flatMap({ [Color](syntax: $0.expression) }) {
            self.init(colors: colors)
        } else if let stops = call.argument(named: "stops").flatMap({ [Stop](syntax: $0.expression) }) {
            self.init(stops: stops)
        } else {
            return nil
        }
    }
}

extension AnyGradient: SyntaxConvertible {
    /// Parses `.red.gradient` or `AnyGradient(Gradient(colors: [.red, .blue]))`, and `.colorSpace(.perceptual)` after one.
    init?(syntax: ModifierExpr) {
        if let call = syntax.callValue, case .member(let base?, "colorSpace") = call.callee {
            guard call.arguments.count == 1, let gradient = AnyGradient(syntax: base),
                  let space = call.unlabeledArgument(at: 0).flatMap({ Gradient.ColorSpace(syntax: $0.expression) }) else { return nil }
            self = gradient.colorSpace(space)
        } else if case .member(let base?, "gradient") = syntax, let color = Color(syntax: base) {
            self = color.gradient
        } else if case .call(let call) = syntax,
                  call.isInitializerCall(for: "AnyGradient", allowImplicitInit: false),
                  call.arguments.count == 1,
                  let gradient = call.unlabeledArgument(at: 0).flatMap({ Gradient(syntax: $0.expression) }) {
            self.init(gradient)
        } else {
            return nil
        }
    }
}

extension Gradient.ColorSpace: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBases: ["Gradient.ColorSpace", "ColorSpace"]) {
        case "perceptual": self = .perceptual
        case "device": self = .device
        default: return nil
        }
    }
}
