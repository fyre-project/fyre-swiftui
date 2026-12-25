import Foundation
import SwiftUI
import FyreBridge

/// Modifier for Apple Pencil squeeze gesture events.
#if os(iOS) || os(macOS) || os(visionOS)
enum OnPencilSqueezeModifier: @unchecked Sendable {
    case onPencilSqueeze(perform: String)
}

extension OnPencilSqueezeModifier: RuntimeViewModifier {
    static var baseName: String { "onPencilSqueeze" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["perform"], maxUnlabeled: 0, modifier: "OnPencilSqueezeModifier")
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnPencilSqueezeModifier").rawValue
        } ?? "pencilSqueeze"
        self = .onPencilSqueeze(perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onPencilSqueeze(perform: let perform):
            if #available(iOS 17.5, macOS 14.0, visionOS 26.2, *) {
                OnPencilSqueezeBody(content: _content, eventName: perform)
            } else {
                _content
            }
        }
    }
}

@MainActor
private enum OnPencilSqueezeCodec {
    static let jsonEncoder = JSONEncoder()
}

@available(iOS 17.5, macOS 14.0, visionOS 26.2, *)
private struct OnPencilSqueezeBody<Content: View>: View {
    private static var throttleInterval: Duration { .milliseconds(33) }
    @MainActor
    private static var jsonEncoder: JSONEncoder { OnPencilSqueezeCodec.jsonEncoder }

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var lastDispatchTime: ContinuousClock.Instant?
    @State private var lastDispatchedPayload: PencilSqueezeGesturePhaseValue?
    @State private var pendingTrailingTask: Task<Void, Never>?

    let content: Content
    let eventName: String

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content
            .onPencilSqueeze { phase in
                guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
                let payload = PencilSqueezeGesturePhaseValue(phase)
                switch phase {
                case .active:
                    emitActiveThrottled(payload: payload, nodeID: activeNode.id, session: activeSession)
                case .ended, .failed:
                    pendingTrailingTask?.cancel()
                    pendingTrailingTask = nil
                    lastDispatchTime = nil
                    lastDispatchedPayload = nil
                    dispatch(payload: payload, nodeID: activeNode.id, session: activeSession)
                }
            }
            .onDisappear {
                pendingTrailingTask?.cancel()
                pendingTrailingTask = nil
            }
    }

    private func emitActiveThrottled(
        payload: PencilSqueezeGesturePhaseValue,
        nodeID: FyreNodeID,
        session: FyreTabSession
    ) {
        if payload == lastDispatchedPayload, pendingTrailingTask == nil {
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
                    guard payload != lastDispatchedPayload else { return }
                    lastDispatchTime = ContinuousClock.now
                    lastDispatchedPayload = payload
                    dispatch(payload: payload, nodeID: nodeID, session: session)
                }
                return
            }
        }

        pendingTrailingTask?.cancel()
        pendingTrailingTask = nil
        lastDispatchTime = now
        lastDispatchedPayload = payload
        dispatch(payload: payload, nodeID: nodeID, session: session)
    }

    private func dispatch(
        payload: PencilSqueezeGesturePhaseValue,
        nodeID: FyreNodeID,
        session: FyreTabSession
    ) {
        let detailJSON = (try? Self.jsonEncoder.encode(payload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        session.dispatchCustomEvent(nodeID, name: eventName, detailJSON: detailJSON, isFromUser: true, isPress: false)
    }
}

@available(iOS 17.5, macOS 14.0, visionOS 26.2, *)
private struct PencilSqueezeGesturePhaseValue: Encodable, Equatable, Sendable {
    let phase: String
    let hoverPose: PencilHoverPoseValue?

    init(_ gesturePhase: PencilSqueezeGesturePhase) {
        switch gesturePhase {
        case .active(let value):
            self.phase = "active"
            self.hoverPose = value.hoverPose.map { PencilHoverPoseValue($0) }
        case .ended(let value):
            self.phase = "ended"
            self.hoverPose = value.hoverPose.map { PencilHoverPoseValue($0) }
        case .failed:
            self.phase = "failed"
            self.hoverPose = nil
        }
    }
}

@available(iOS 17.5, macOS 14.0, visionOS 26.2, *)
private struct PencilHoverPoseValue: Encodable, Equatable, Sendable {
    let location: [String: Double]
    let anchor: [String: Double]
    let zDistance: Double?
    let altitude: Double
    let azimuth: Double
    let roll: Double

    private static func quantize(_ value: Double, scale: Double = 100.0) -> Double {
        guard value.isFinite else { return 0 }
        return (value * scale).rounded() / scale
    }

    init(_ pose: PencilHoverPose) {
        self.location = [
            "x": Self.quantize(Double(pose.location.x), scale: 2.0),
            "y": Self.quantize(Double(pose.location.y), scale: 2.0)
        ]
        self.anchor = [
            "x": Self.quantize(Double(pose.anchor.x)),
            "y": Self.quantize(Double(pose.anchor.y))
        ]
        self.zDistance = Self.quantize(Double(pose.zDistance))
        self.altitude = Self.quantize(pose.altitude.radians)
        self.azimuth = Self.quantize(pose.azimuth.radians)
        self.roll = Self.quantize(pose.roll.radians)
    }
}
#endif
