import SwiftUI

#if !os(visionOS)
/// Chooses how a glass effect comes and goes: `.matchedGeometry`, `.materialize` or `.identity`.
///
/// ```vml
/// <Text style='glassEffect().glassEffectID("play", in: glass).glassEffectTransition(.materialize)'>Play</Text>
/// ```
enum GlassEffectTransitionModifier: @unchecked Sendable {
    case glassEffectTransition(SwiftUI.GlassEffectTransition)
}

extension GlassEffectTransitionModifier: RuntimeViewModifier {
    static var baseName: String { "glassEffectTransition" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "GlassEffectTransitionModifier")
        guard let argument = syntax.unlabeledArgument(at: 0),
              let transition = SwiftUI.GlassEffectTransition(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "GlassEffectTransitionModifier",
                argument: "transition",
                reason: "expected .matchedGeometry, .materialize or .identity"
            )
        }
        self = .glassEffectTransition(transition)
    }

    func body(content: Content) -> some View {
        switch self {
        case .glassEffectTransition(let transition): content.glassEffectTransition(transition)
        }
    }
}
#endif
