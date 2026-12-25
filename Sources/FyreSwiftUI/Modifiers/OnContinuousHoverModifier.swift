import Foundation
import SwiftUI
import FyreBridge

/// Modifier for handling continuous hover state changes on views with location information.
/// Reports hover state via `FyreTabSession.setHover` and dispatches a custom event with phase and location.
#if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
@available(iOS 16.0, macOS 13.0, tvOS 16.0, visionOS 1.0, *)
enum OnContinuousHoverModifier: @unchecked Sendable {
    case onContinuousHover(coordinateSpace: ParsedCoordinateSpace, perform: String)
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, visionOS 1.0, *)
extension OnContinuousHoverModifier: RuntimeViewModifier {
    static var baseName: String { "onContinuousHover" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["coordinateSpace", "perform"],
            maxUnlabeled: 0,
            modifier: "OnContinuousHoverModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnContinuousHoverModifier").rawValue
        } ?? "continuousHover"
        let space: ParsedCoordinateSpace = try syntax.parseDefaultArgument(
            named: "coordinateSpace", default: .local, modifier: "OnContinuousHoverModifier"
        )
        self = .onContinuousHover(coordinateSpace: space, perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onContinuousHover(let space, let perform):
            OnContinuousHoverModifierBody(coordinateSpace: space, eventName: perform, content: _content)
        }
    }
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, visionOS 1.0, *)
private struct OnContinuousHoverModifierBody<Content: View>: View {
    private static var throttleInterval: Duration { .milliseconds(33) }

    private struct QuantizedPoint: Equatable, Sendable {
        let x: Double
        let y: Double
    }

    let coordinateSpace: ParsedCoordinateSpace
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var lastDispatchTime: ContinuousClock.Instant?
    @State private var lastDispatchedPoint: QuantizedPoint?
    @State private var pendingTrailingTask: Task<Void, Never>?

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content
            .onContinuousHover(coordinateSpace: coordinateSpace) { phase in
                guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
                switch phase {
                case .active(let location):
                    activeSession.setHover(activeNode.id, isHovering: true)
                    let point = QuantizedPoint(
                        x: Self.quantize(location.x),
                        y: Self.quantize(location.y)
                    )
                    emitActiveThrottled(point: point, nodeID: activeNode.id, session: activeSession)
                case .ended:
                    pendingTrailingTask?.cancel()
                    pendingTrailingTask = nil
                    lastDispatchTime = nil
                    lastDispatchedPoint = nil
                    activeSession.setHover(activeNode.id, isHovering: false)
                    activeSession.dispatchCustomEvent(
                        activeNode.id,
                        name: eventName,
                        detail: [
                            "phase": "ended",
                            "location": NSNull()
                        ]
                    )
                @unknown default:
                    pendingTrailingTask?.cancel()
                    pendingTrailingTask = nil
                    lastDispatchTime = nil
                    lastDispatchedPoint = nil
                    activeSession.setHover(activeNode.id, isHovering: false)
                    activeSession.dispatchCustomEvent(
                        activeNode.id,
                        name: eventName,
                        detail: [
                            "phase": "unknown",
                            "location": NSNull()
                        ]
                    )
                }
            }
            .onDisappear {
                pendingTrailingTask?.cancel()
                pendingTrailingTask = nil
            }
    }

    private static func quantize(_ value: CGFloat) -> Double {
        let d = Double(value)
        guard d.isFinite else { return 0 }
        return d.rounded()
    }

    private func emitActiveThrottled(
        point: QuantizedPoint,
        nodeID: FyreNodeID,
        session: FyreTabSession
    ) {
        if point == lastDispatchedPoint, pendingTrailingTask == nil {
            return
        }

        let now = ContinuousClock.now
        if let lastTime = lastDispatchTime {
            let elapsed = lastTime.duration(to: now)
            if elapsed < Self.throttleInterval {
                let remaining = max(Duration.milliseconds(1), Self.throttleInterval - elapsed)
                pendingTrailingTask?.cancel()
                pendingTrailingTask = Task { @MainActor in
                    do {
                        try await Task.sleep(for: remaining)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    pendingTrailingTask = nil
                    guard point != lastDispatchedPoint else { return }
                    lastDispatchTime = ContinuousClock.now
                    lastDispatchedPoint = point
                    dispatchActive(point: point, nodeID: nodeID, session: session)
                }
                return
            }
        }

        pendingTrailingTask?.cancel()
        pendingTrailingTask = nil
        lastDispatchTime = now
        lastDispatchedPoint = point
        dispatchActive(point: point, nodeID: nodeID, session: session)
    }

    private func dispatchActive(point: QuantizedPoint, nodeID: FyreNodeID, session: FyreTabSession) {
        session.dispatchCustomEvent(
            nodeID,
            name: eventName,
            detail: [
                "phase": "active",
                "location": ["x": point.x, "y": point.y]
            ]
        )
    }
}
#endif
