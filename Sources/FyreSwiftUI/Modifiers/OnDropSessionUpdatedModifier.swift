import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// Tells the page how a drop onto this view goes on: `onDropSessionUpdated(sessionChanged)`.
///
/// The event has the `phase`, the `count` of items, their `ids` if they come from a `dragContainer`, and the
/// `location`, and at the end the `operation`. The page gets one for each new phase, not for each movement.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum OnDropSessionUpdatedModifier: Sendable {
    case onDropSessionUpdated(perform: String)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension OnDropSessionUpdatedModifier: RuntimeViewModifier {
    public static var baseName: String { "onDropSessionUpdated" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnDropSessionUpdatedModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let name = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "event name")
        }
        self = .onDropSessionUpdated(perform: try FyreEventName(name, modifier: modifier).rawValue)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onDropSessionUpdated(let perform):
            OnDropSessionUpdatedBody(eventName: perform, content: content)
        }
    }
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
private struct OnDropSessionUpdatedBody<Content: View>: View {
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: false)
    @State private var last: String?

    var body: some View {
        let send = events.send
        content.onDropSessionUpdated { session in
            var detail: [String: Any] = [
                "count": session.itemsCount,
                "location": ["x": session.location.x.rounded(), "y": session.location.y.rounded()],
            ]
            detail["ids"] = session.localSession?.draggedItemIDs(for: String.self)
            switch session.phase {
            case .entering: detail["phase"] = "entering"
            case .active: detail["phase"] = "active"
            case .exiting: detail["phase"] = "exiting"
            case .ended(let operation):
                detail["phase"] = "ended"
                detail["operation"] = String(describing: operation)
            case .dataTransferCompleted: detail["phase"] = "dataTransferCompleted"
            @unknown default: detail["phase"] = "unknown"
            }
            let now = "\(session.phase) \(session.itemsCount)"
            guard now != last else { return }
            last = now
            send(eventName, detail)
        }
    }
}
#endif
