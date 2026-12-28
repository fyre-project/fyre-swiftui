import SwiftUI

/// Says whether a button acts again and again while people hold it: `.enabled`, `.disabled` or `.automatic`.
///
/// ```vml
/// <Button style="buttonRepeatBehavior(.enabled)">Louder</Button>
/// ```
enum ButtonRepeatBehaviorModifier: @unchecked Sendable {
    case buttonRepeatBehavior(ButtonRepeatBehavior)
}

extension ButtonRepeatBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "buttonRepeatBehavior" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ButtonRepeatBehaviorModifier")
        guard let behavior = syntax.unlabeledArgument(at: 0).flatMap({ ButtonRepeatBehavior(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ButtonRepeatBehaviorModifier", argument: "behavior")
        }
        self = .buttonRepeatBehavior(behavior)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .buttonRepeatBehavior(let behavior):
            _content.buttonRepeatBehavior(behavior)
        }
    }
}
