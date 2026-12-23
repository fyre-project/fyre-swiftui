import SwiftUI

#if os(visionOS)

/// Sends an event with the size and the position of a view in space, whenever one of them changes:
/// `onGeometryChange3D(action: moved)`.
public enum OnGeometryChange3DModifier: Sendable {
    case onGeometryChange3D(action: String)
}

extension OnGeometryChange3DModifier: RuntimeViewModifier {
    public static var baseName: String { "onGeometryChange3D" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnGeometryChange3DModifier"
        try syntax.validateArguments(allowedLabels: ["action"], maxUnlabeled: 0, modifier: modifier)
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "geometryChange3D"
        self = .onGeometryChange3D(action: action)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onGeometryChange3D(let action):
            OnGeometryChange3DBody(eventName: action, content: content)
        }
    }
}

private extension Rect3D {
    /// Rounded to half points, so that the layout cannot send an event for a change that nobody sees.
    var detail: [String: Double] {
        [
            "x": origin.x, "y": origin.y, "z": origin.z,
            "width": size.width, "height": size.height, "depth": size.depth,
        ].mapValues { $0.isFinite ? ($0 * 2).rounded() / 2 : 0 }
    }
}

private struct OnGeometryChange3DBody<Content: View>: View {
    let eventName: String
    let content: Content

    private var events = ThrottledEventSender()

    init(eventName: String, content: Content) {
        self.eventName = eventName
        self.content = content
    }

    var body: some View {
        let send = events.send
        let nodeID = events.nodeID
        content
            .onGeometryChange3D(for: ThrottledEventSender.Report?.self) { proxy in
                nodeID.map { .init(nodeID: $0, detail: proxy.frame(in: .global).detail) }
            } action: { report in
                if let report { send(eventName, report) }
            }
            .onDisappear { events.cancel() }
    }
}
#endif
