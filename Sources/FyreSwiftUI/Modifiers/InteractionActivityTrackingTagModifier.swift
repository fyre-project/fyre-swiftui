import SwiftUI

/// Names an element for the system, which measures what people do with it, such as scrolling.
///
/// ```vml
/// <List style="interactionActivityTrackingTag('orders')">
///     <Text>Order 42</Text>
/// </List>
/// ```
enum InteractionActivityTrackingTagModifier: @unchecked Sendable {
    case interactionActivityTrackingTag(String)
}

extension InteractionActivityTrackingTagModifier: RuntimeViewModifier {
    static var baseName: String { "interactionActivityTrackingTag" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "InteractionActivityTrackingTagModifier")
        guard let tag = syntax.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "InteractionActivityTrackingTagModifier", argument: "tag")
        }
        self = .interactionActivityTrackingTag(tag)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .interactionActivityTrackingTag(let tag):
            _content.interactionActivityTrackingTag(tag)
        }
    }
}
