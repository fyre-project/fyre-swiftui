import SwiftUI
/// Says whether people can take a view out of a `touchBar`: not with `.required`, but with `.default`, and with `.optional` they have to put it there
/// first. The text names the view for the system.
///
/// ```vml
/// <TextField name="note" style="touchBar(:tools)">
///     <Button template="tools" style="touchBarItemPresence(.optional('bold'))">Bold</Button>
/// </TextField>
/// ```
#if os(macOS)
enum TouchBarItemPresenceModifier: @unchecked Sendable {
    case touchBarItemPresence(SwiftUI.TouchBarItemPresence)
}

extension TouchBarItemPresenceModifier: RuntimeViewModifier {
    static var baseName: String { "touchBarItemPresence" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "TouchBarItemPresenceModifier")
        guard let value = syntax.unlabeledArgument(at: 0)
            .flatMap({ SwiftUI.TouchBarItemPresence(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "TouchBarItemPresenceModifier", argument: "presence")
        }
        self = .touchBarItemPresence(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .touchBarItemPresence(let value):
            _content.touchBarItemPresence(value)
        }
    }
}
#endif
