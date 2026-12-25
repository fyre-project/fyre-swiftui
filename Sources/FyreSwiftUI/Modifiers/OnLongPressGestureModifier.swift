import SwiftUI
import FyreBridge

/// Modifier for handling long press gestures on views.
public enum OnLongPressGestureModifier: @unchecked Sendable {
    /// `inputKinds` is the raw value of `GestureInputKinds`, which OS 27 has.
    case onLongPressGesture(minimumDuration: Double, maximumDistance: CGFloat, inputKinds: Int8?, perform: String)
}

extension OnLongPressGestureModifier: RuntimeViewModifier {
    public static var baseName: String { "onLongPressGesture" }

    public init(syntax: ModifierCall) throws {
        #if os(tvOS)
        let allowedLabels: Set = ["minimumDuration", "perform"]
        #else
        let allowedLabels: Set = ["minimumDuration", "maximumDistance", "inputKinds", "perform"]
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

        let inputKinds = try syntax.inputKinds(modifier: "OnLongPressGestureModifier")
        self = .onLongPressGesture(
            minimumDuration: minimumDuration, maximumDistance: maximumDistance, inputKinds: inputKinds, perform: perform
        )
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onLongPressGesture(let minimumDuration, let maximumDistance, let inputKinds, let perform):
            OnLongPressGestureModifierBody(
                minimumDuration: minimumDuration.isFinite && minimumDuration > 0 ? minimumDuration : 0.5,
                maximumDistance: maximumDistance.isFinite && maximumDistance > 0 ? maximumDistance : 10,
                inputKinds: inputKinds,
                eventName: perform,
                content: _content
            )
        }
    }
}

private struct OnLongPressGestureModifierBody<Content: View>: View {
    let minimumDuration: Double
    let maximumDistance: CGFloat
    let inputKinds: Int8?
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
        if let inputKinds, #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            content.onLongPressGesture(
                minimumDuration: minimumDuration,
                maximumDistance: maximumDistance,
                inputKinds: GestureInputKinds(rawValue: inputKinds),
                perform: perform
            )
        } else {
            content.onLongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance, perform: perform)
        }
        #endif
    }
}
