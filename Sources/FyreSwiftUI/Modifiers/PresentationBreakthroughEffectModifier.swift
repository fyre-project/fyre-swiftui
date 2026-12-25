import SwiftUI

#if os(visionOS)

/// How a sheet shows through what hides it: `presentationBreakthroughEffect(.prominent)` on what the sheet
/// shows, or `.subtle`, `.none` or `.automatic`.
@available(visionOS 26.0, *)
enum PresentationBreakthroughEffectModifier: Sendable {
    case presentationBreakthroughEffect(BreakthroughEffect)
}

@available(visionOS 26.0, *)
extension PresentationBreakthroughEffectModifier: RuntimeViewModifier {
    static var baseName: String { "presentationBreakthroughEffect" }

    init(syntax: ModifierCall) throws {
        let modifier = "PresentationBreakthroughEffectModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .presentationBreakthroughEffect(try syntax.parseUnlabeledArgument(at: 0, name: "effect", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .presentationBreakthroughEffect(let effect):
            content.presentationBreakthroughEffect(effect)
        }
    }
}
#endif
