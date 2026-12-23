import SwiftUI

#if os(tvOS)

/// Tells the page when the user keeps a finger on the remote:
/// `onLongTouchGesture(minimumDuration: 1, perform: touched, onTouchingChanged: touching)`.
///
/// The second event says whether the user `isTouching` the remote.
public enum OnLongTouchGestureModifier: Sendable {
    case onLongTouchGesture(minimumDuration: Double, perform: String, onTouchingChanged: String?)
}

extension OnLongTouchGestureModifier: RuntimeViewModifier {
    public static var baseName: String { "onLongTouchGesture" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnLongTouchGestureModifier"
        try syntax.validateArguments(
            allowedLabels: ["minimumDuration", "perform", "onTouchingChanged"], modifier: modifier
        )
        let minimumDuration = try syntax.parseDefaultArgument(
            named: "minimumDuration", default: 0.5, modifier: modifier
        )
        guard minimumDuration.isFinite, minimumDuration > 0 else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "minimumDuration", reason: "minimumDuration must be finite and > 0"
            )
        }
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "longTouch"
        let onTouchingChanged = try syntax.argument(named: "onTouchingChanged").map {
            try FyreEventName($0, modifier: modifier).rawValue
        }
        self = .onLongTouchGesture(
            minimumDuration: minimumDuration, perform: perform, onTouchingChanged: onTouchingChanged
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onLongTouchGesture(let minimumDuration, let perform, let onTouchingChanged):
            OnLongTouchGestureBody(
                minimumDuration: minimumDuration, eventName: perform, touchingName: onTouchingChanged, content: content
            )
        }
    }
}

private struct OnLongTouchGestureBody<Content: View>: View {
    let minimumDuration: Double
    let eventName: String
    let touchingName: String?
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        content.onLongTouchGesture(minimumDuration: minimumDuration) {
            send(eventName, ["minimumDuration": minimumDuration])
        } onTouchingChanged: { isTouching in
            if let touchingName {
                send(touchingName, ["isTouching": isTouching])
            }
        }
    }
}
#endif
