import SwiftUI

/// Modifier for applying SwiftUI transitions to views.
///
/// ## Examples
/// * `transition(.opacity)`
/// * `transition(.blurReplace)`
/// * `transition(.move(edge: .bottom).combined(with: .opacity))`
/// * `transition(.asymmetric(insertion: .push(from: .trailing), removal: .scale(scale: 0.7)))`
enum TransitionModifier: @unchecked Sendable {
    case transition(AnyTransition)
    case blurReplace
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
        if arg.expression.memberName(allowingBases: ["AnyTransition", "BlurReplaceTransition"]) == "blurReplace" {
            self = .blurReplace
            return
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
        case .blurReplace:
            if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
                _content.transition(.blurReplace)
            } else {
                _content.transition(.opacity)
            }
        }
    }
}
