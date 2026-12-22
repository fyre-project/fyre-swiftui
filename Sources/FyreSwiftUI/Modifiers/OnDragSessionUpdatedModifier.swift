import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// Tells the page how a drag from here goes on: `onDragSessionUpdated(sessionChanged)`.
///
/// The event has the `phase`, the dragged `ids` of a `dragContainer` and the `location`, and at the end the
/// `operation`. The page gets one for each new phase, not for each movement.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum OnDragSessionUpdatedModifier: Sendable {
    case onDragSessionUpdated(perform: String)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension OnDragSessionUpdatedModifier: RuntimeViewModifier {
    public static var baseName: String { "onDragSessionUpdated" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnDragSessionUpdatedModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let name = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "event name")
        }
        self = .onDragSessionUpdated(perform: try FyreEventName(name, modifier: modifier).rawValue)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onDragSessionUpdated(let perform):
            OnDragSessionUpdatedBody(eventName: perform, content: content)
        }
    }
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
private struct OnDragSessionUpdatedBody<Content: View>: View {
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: false)
    @State private var last: String?

    var body: some View {
        let send = events.send
        content.onDragSessionUpdated { session in
            var detail: [String: Any] = [
                "ids": session.draggedItemIDs(for: String.self),
                "location": ["x": session.location.x.rounded(), "y": session.location.y.rounded()],
            ]
            switch session.phase {
            case .initial: detail["phase"] = "initial"
            case .active: detail["phase"] = "active"
            case .ending(let operation):
                detail["phase"] = "ending"
                detail["operation"] = String(describing: operation)
            case .ended(let operation):
                detail["phase"] = "ended"
                detail["operation"] = String(describing: operation)
            case .dataTransferCompleted: detail["phase"] = "dataTransferCompleted"
            @unknown default: detail["phase"] = "unknown"
            }
            let now = "\(session.phase)"
            guard now != last else { return }
            last = now
            send(eventName, detail)
        }
    }
}
#endif
