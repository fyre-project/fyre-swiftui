import SwiftUI

/// Says how an element comes and goes while the page changes with an animation.
///
/// ```vml
/// <VStack open="true" style="animation(.default, value: open)">
///     <Text style="transition(.move(edge: .bottom).combined(with: .opacity))">3 new messages</Text>
/// </VStack>
/// ```
///
/// Others are `.slide`, `.scale(0.7)`, `.push(from: .trailing)`, `.blurReplace`, `.symbolEffect(.drawOn)` for a symbol, and
/// `.asymmetric(insertion: .opacity, removal: .slide)`. Each can have its own time with `.opacity.animation(.easeIn(duration: 1))`.
enum TransitionModifier: @unchecked Sendable {
    case transition(AnyTransition)
}

extension TransitionModifier: RuntimeViewModifier {
    static var baseName: String { "transition" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TransitionModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "TransitionModifier", argument: "transition")
        }
        guard let value = AnyTransition(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "TransitionModifier",
                argument: "transition",
                reason: "could not parse '\(arg.expression.boundedDescription())' as AnyTransition"
            )
        }
        self = .transition(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .transition(let transition):
            _content.transition(transition)
        }
    }
}
