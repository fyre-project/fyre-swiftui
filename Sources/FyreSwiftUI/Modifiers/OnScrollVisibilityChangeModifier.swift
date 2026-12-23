import SwiftUI

/// Tells the page when an element scrolls into view or out of it: `onScrollVisibilityChange(threshold: 0.5, rowShown)`.
///
/// The event says whether the element is `visible`. `threshold` is how much of it has to show.
public enum OnScrollVisibilityChangeModifier: Sendable {
    case onScrollVisibilityChange(threshold: Double, perform: String)
}

extension OnScrollVisibilityChangeModifier: RuntimeViewModifier {
    public static var baseName: String { "onScrollVisibilityChange" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnScrollVisibilityChangeModifier"
        try syntax.validateArguments(allowedLabels: ["threshold"], maxUnlabeled: 2, modifier: modifier)
        let threshold = try syntax.parseDefaultArgument(named: "threshold", default: 0.5, modifier: modifier)
        guard (0...1).contains(threshold) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "threshold", reason: "expected a number from 0 to 1"
            )
        }
        let names = syntax.arguments.filter { $0.label == nil }
        guard names.count == 1 else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "event name")
        }
        self = .onScrollVisibilityChange(
            threshold: threshold, perform: try FyreEventName(names[0], modifier: modifier).rawValue
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onScrollVisibilityChange(let threshold, let perform):
            OnScrollVisibilityChangeBody(threshold: threshold, eventName: perform, content: content)
        }
    }
}

private struct OnScrollVisibilityChangeBody<Content: View>: View {
    let threshold: Double
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: false)

    var body: some View {
        let send = events.send
        content.onScrollVisibilityChange(threshold: threshold) { isVisible in
            send(eventName, ["visible": isVisible])
        }
    }
}
