import SwiftUI
import FyreBridge

/// Modifier for handling long press gestures on views.
public enum OnLongPressGestureModifier: @unchecked Sendable {
    case onLongPressGesture(minimumDuration: Double, maximumDistance: CGFloat, perform: String)
}

extension OnLongPressGestureModifier: RuntimeViewModifier {
    public static var baseName: String { "onLongPressGesture" }

    public init(syntax: ModifierCall) throws {
        #if os(tvOS)
        let allowedLabels: Set = ["minimumDuration", "perform"]
        #else
        let allowedLabels: Set = ["minimumDuration", "maximumDistance", "perform"]
        #endif
        try syntax.validateArguments(
            allowedLabels: allowedLabels,
            maxUnlabeled: 0,
            modifier: "OnLongPressGestureModifier"
        )

        let minimumDuration: Double
        if let durationArg = syntax.argument(named: "minimumDuration") {
            guard let parsed = Double(positiveFiniteSyntax: durationArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "OnLongPressGestureModifier",
                    argument: "minimumDuration",
                    reason: "minimumDuration must be finite and > 0"
                )
            }
            minimumDuration = parsed
        } else {
            minimumDuration = 0.5
        }

        let maximumDistance: CGFloat
        if let distanceArg = syntax.argument(named: "maximumDistance") {
            guard let parsed = CGFloat(positiveFiniteSyntax: distanceArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "OnLongPressGestureModifier",
                    argument: "maximumDistance",
                    reason: "maximumDistance must be finite and > 0"
                )
            }
            maximumDistance = parsed
        } else {
            maximumDistance = 10
        }

        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnLongPressGestureModifier").rawValue
        } ?? "longPress"

        self = .onLongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance, perform: perform)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onLongPressGesture(let minimumDuration, let maximumDistance, let perform):
            OnLongPressGestureModifierBody(
                minimumDuration: minimumDuration.isFinite && minimumDuration > 0 ? minimumDuration : 0.5,
                maximumDistance: maximumDistance.isFinite && maximumDistance > 0 ? maximumDistance : 10,
                eventName: perform,
                content: _content
            )
        }
    }
}

private struct OnLongPressGestureModifierBody<Content: View>: View {
    let minimumDuration: Double
    let maximumDistance: CGFloat
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        let perform = {
            guard !frozen, let activeNode, let activeSession else { return }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detail: ["minimumDuration": minimumDuration],
                isFromUser: true
            )
        }

        // A remote does not move, so Apple TV has no distance.
        #if os(tvOS)
        content.onLongPressGesture(minimumDuration: minimumDuration, perform: perform)
        #else
        content.onLongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance, perform: perform)
        #endif
    }
}
