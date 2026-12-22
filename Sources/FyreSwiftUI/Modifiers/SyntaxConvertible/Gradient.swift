import SwiftUI

extension Gradient: SyntaxConvertible {
    /// Parses `Gradient(colors: [.red, .blue])` or `.init(stops: [.init(color: .red, location: 0)])`.
    public init?(syntax: ModifierExpr) {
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

extension Gradient.ColorSpace: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBases: ["Gradient.ColorSpace", "ColorSpace"]) {
        case "perceptual": self = .perceptual
        case "device": self = .device
        default: return nil
        }
    }
}
