import SwiftUI
import FyreBridge

/// The geometry property to observe for `onGeometryChange` modifier.
public enum GeometryProperty: String, Sendable {
    case size
    case frame
    case origin
    case safeAreaInsets
}

/// Modifier for tracking geometry changes and dispatching custom events via `FyreTabSession`.
public enum OnGeometryChangeModifier: @unchecked Sendable {
    case onGeometryChange(for: GeometryProperty, action: String)
}

extension OnGeometryChangeModifier: RuntimeViewModifier {
    public static var baseName: String { "onGeometryChange" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["for", "action"],
            maxUnlabeled: 0,
            modifier: "OnGeometryChangeModifier"
        )

        guard let forArg = syntax.argument(named: "for") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "OnGeometryChangeModifier", argument: "for")
        }

        let propertyName = forArg.expression.memberName(allowingBase: "GeometryProperty")
            ?? forArg.expression.identifierName
            ?? String(syntax: forArg.expression)
        guard let propertyName, let property = GeometryProperty(rawValue: propertyName) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "OnGeometryChangeModifier",
                argument: "for",
                reason: "expected .size, .frame, .origin, or .safeAreaInsets"
            )
        }

        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "OnGeometryChangeModifier").rawValue
        } ?? "geometryChange"

        self = .onGeometryChange(for: property, action: action)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onGeometryChange(let property, let action):
            OnGeometryChangeModifierBody(property: property, eventName: action, content: _content)
        }
    }
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
private struct OnGeometryChangeModifierBody<Content: View>: View {
    private static var throttleInterval: Duration { .milliseconds(33) }

    let property: GeometryProperty
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var lastDispatchTime: ContinuousClock.Instant?
    @State private var lastDispatchedPayload: QuantizedPayload?
    @State private var pendingTrailingTask: Task<Void, Never>?

    var body: some View {
        let nodeID = isFrozenSnapshot || fyreContext.isFrozenSnapshot ? nil : (node ?? fyreContext.node)?.id
        let activeSession = session ?? fyreContext.session

        content.onGeometryChange(for: QuantizedPayload?.self) { [property] proxy in
            nodeID.map { QuantizedPayload(property, of: proxy, nodeID: $0) }
        } action: { payload in
            if let payload, let activeSession { emitThrottled(payload: payload, session: activeSession) }
        }
        .onDisappear {
            pendingTrailingTask?.cancel()
            pendingTrailingTask = nil
        }
    }

    private func emitThrottled(payload: QuantizedPayload, session: FyreTabSession) {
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
                    dispatch(payload: payload, session: session)
                }
                return
            }
        }

        pendingTrailingTask?.cancel()
        pendingTrailingTask = nil
        lastDispatchTime = now
        lastDispatchedPayload = payload
        dispatch(payload: payload, session: session)
    }

    private func dispatch(payload: QuantizedPayload, session: FyreTabSession) {
        let detail: [String: Any] = switch property {
        case .size:
            ["width": payload.a, "height": payload.b]
        case .frame:
            ["x": payload.a, "y": payload.b, "width": payload.c, "height": payload.d]
        case .origin:
            ["x": payload.a, "y": payload.b]
        case .safeAreaInsets:
            ["top": payload.a, "leading": payload.b, "bottom": payload.c, "trailing": payload.d]
        }
        session.dispatchCustomEvent(payload.nodeID, name: eventName, detail: detail)
    }
}

private struct QuantizedPayload: Equatable, Sendable {
    /// Another node belongs to a page that knows nothing yet.
    let nodeID: FyreNodeID
    let a: Double
    let b: Double
    var c = 0.0
    var d = 0.0

    init(_ property: GeometryProperty, of proxy: GeometryProxy, nodeID: FyreNodeID) {
        self.nodeID = nodeID
        // Quantize to 0.5pt to coalesce sub-pixel layout jitter while remaining accurate.
        func quantize(_ value: CGFloat) -> Double {
            value.isFinite ? (Double(value) * 2.0).rounded() / 2.0 : 0
        }
        // Reading it makes SwiftUI follow every scroll.
        var frame: CGRect { proxy.frame(in: .global) }
        switch property {
        case .size:
            a = quantize(proxy.size.width)
            b = quantize(proxy.size.height)
        case .frame:
            a = quantize(frame.origin.x)
            b = quantize(frame.origin.y)
            c = quantize(frame.width)
            d = quantize(frame.height)
        case .origin:
            a = quantize(frame.origin.x)
            b = quantize(frame.origin.y)
        case .safeAreaInsets:
            a = quantize(proxy.safeAreaInsets.top)
            b = quantize(proxy.safeAreaInsets.leading)
            c = quantize(proxy.safeAreaInsets.bottom)
            d = quantize(proxy.safeAreaInsets.trailing)
        }
    }
}
