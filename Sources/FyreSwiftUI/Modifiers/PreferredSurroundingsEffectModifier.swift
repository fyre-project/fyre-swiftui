import SwiftUI

#if os(visionOS)

/// How the room around the person looks: `preferredSurroundingsEffect(.dark)`, `.semiDark`, `.ultraDark`,
/// `.dim(intensity: 0.5)`, `.colorMultiply(.red)` or `nil`.
public enum PreferredSurroundingsEffectModifier: @unchecked Sendable {
    case preferredSurroundingsEffect(SurroundingsEffect?)
}

extension PreferredSurroundingsEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "preferredSurroundingsEffect" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PreferredSurroundingsEffectModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "effect")
        }
        self = .preferredSurroundingsEffect(
            try syntax.parseOptionalUnlabeledArgument(at: 0, name: "effect", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .preferredSurroundingsEffect(let effect):
            content.preferredSurroundingsEffect(effect)
        }
    }
}

extension SurroundingsEffect: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let call = syntax.callValue {
            guard call.arguments.count == 1, let argument = call.arguments.first else { return nil }
            switch call.callee.memberName(allowingBase: "SurroundingsEffect") {
            case "dim" where argument.label == "intensity":
                guard let intensity = Double(syntax: argument.expression), intensity.isFinite else { return nil }
                self = .dim(intensity: intensity)
            case "colorMultiply" where argument.label == nil:
                guard let color = Color(syntax: argument.expression) else { return nil }
                self = .colorMultiply(color)
            default:
                return nil
            }
            return
        }
        switch syntax.memberName(allowingBase: "SurroundingsEffect") {
        case "semiDark": self = .semiDark
        case "dark": self = .dark
        case "ultraDark": self = .ultraDark
        default: return nil
        }
    }
}
#endif
