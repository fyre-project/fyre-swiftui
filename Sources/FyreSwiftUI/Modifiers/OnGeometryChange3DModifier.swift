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

/// Rounded to half points, so that the layout cannot send an event for a change that nobody sees.
private struct Box3D: Equatable {
    let detail: [String: Double]

    init(_ frame: Rect3D) {
        detail = [
            "x": frame.origin.x, "y": frame.origin.y, "z": frame.origin.z,
            "width": frame.size.width, "height": frame.size.height, "depth": frame.size.depth,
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
        content.onGeometryChange3D(for: Box3D.self) { proxy in
            Box3D(proxy.frame(in: .global))
        } action: { box in
            send(eventName, box.detail)
        }
        .onDisappear { events.cancel() }
    }
}
#endif
