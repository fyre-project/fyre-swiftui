import SwiftUI

/// Modifier for tagging views for interaction activity tracking.
///
/// Usage:
/// ```html
/// <button modifiers='interactionActivityTrackingTag("myButton")'>Click me</button>
/// ```
@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
enum InteractionActivityTrackingTagModifier: @unchecked Sendable {
    case interactionActivityTrackingTag(String)
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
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
