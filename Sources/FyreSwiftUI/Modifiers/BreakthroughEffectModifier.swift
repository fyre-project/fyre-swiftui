import SwiftUI

#if os(visionOS)

/// How a view shows through what hides it: `breakthroughEffect(.subtle)`, or `.prominent`, `.none` or `.automatic`.
@available(visionOS 26.0, *)
public enum BreakthroughEffectModifier: Sendable {
    case breakthroughEffect(BreakthroughEffect)
}

@available(visionOS 26.0, *)
extension BreakthroughEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "breakthroughEffect" }

    public init(syntax: ModifierCall) throws {
        let modifier = "BreakthroughEffectModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .breakthroughEffect(try syntax.parseUnlabeledArgument(at: 0, name: "effect", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .breakthroughEffect(let effect):
            content.breakthroughEffect(effect)
        }
    }
}
#endif
