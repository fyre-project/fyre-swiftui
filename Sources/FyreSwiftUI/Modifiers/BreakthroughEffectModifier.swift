import SwiftUI

#if os(visionOS)

/// How a view shows through what hides it: `breakthroughEffect(.subtle)`, or `.prominent`, `.none` or `.automatic`.
@available(visionOS 26.0, *)
enum BreakthroughEffectModifier: Sendable {
    case breakthroughEffect(BreakthroughEffect)
}

@available(visionOS 26.0, *)
extension BreakthroughEffectModifier: RuntimeViewModifier {
    static var baseName: String { "breakthroughEffect" }

    init(syntax: ModifierCall) throws {
        let modifier = "BreakthroughEffectModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .breakthroughEffect(try syntax.parseUnlabeledArgument(at: 0, name: "effect", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .breakthroughEffect(let effect):
            content.breakthroughEffect(effect)
        }
    }
}
#endif
