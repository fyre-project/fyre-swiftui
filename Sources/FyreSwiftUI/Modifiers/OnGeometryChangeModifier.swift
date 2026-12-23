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
    private struct QuantizedPayload: Equatable, Sendable {
        let a: Double
        let b: Double
        let c: Double
        let d: Double
    }

    let property: GeometryProperty
    let eventName: String
    let content: Content

    private var events = ThrottledEventSender()

    init(property: GeometryProperty, eventName: String, content: Content) {
        self.property = property
        self.eventName = eventName
        self.content = content
    }

    var body: some View {
        let send = events.send

        SwiftUI.Group {
            switch property {
            case .size:
                content.onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { newValue in
                    let payload = QuantizedPayload(
                        a: Self.quantize(newValue.width),
                        b: Self.quantize(newValue.height),
                        c: 0,
                        d: 0
                    )
                    send(eventName, detail(of: payload))
                }
            case .frame:
                content.onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { newValue in
                    let payload = QuantizedPayload(
                        a: Self.quantize(newValue.origin.x),
                        b: Self.quantize(newValue.origin.y),
                        c: Self.quantize(newValue.width),
                        d: Self.quantize(newValue.height)
                    )
                    send(eventName, detail(of: payload))
                }
            case .origin:
                content.onGeometryChange(for: CGPoint.self) { proxy in
                    proxy.frame(in: .global).origin
                } action: { newValue in
                    let payload = QuantizedPayload(
                        a: Self.quantize(newValue.x),
                        b: Self.quantize(newValue.y),
                        c: 0,
                        d: 0
                    )
                    send(eventName, detail(of: payload))
                }
            case .safeAreaInsets:
                content.onGeometryChange(for: EdgeInsets.self) { proxy in
                    proxy.safeAreaInsets
                } action: { newValue in
                    let payload = QuantizedPayload(
                        a: Self.quantize(newValue.top),
                        b: Self.quantize(newValue.leading),
                        c: Self.quantize(newValue.bottom),
                        d: Self.quantize(newValue.trailing)
                    )
                    send(eventName, detail(of: payload))
                }
            }
        }
        .onDisappear { events.cancel() }
    }

    private static func quantize(_ value: CGFloat) -> Double {
        let doubleValue = Double(value)
        guard doubleValue.isFinite else { return 0 }
        // Quantize to 0.5pt to coalesce sub-pixel layout jitter while remaining accurate.
        return (doubleValue * 2.0).rounded() / 2.0
    }

    private func detail(of payload: QuantizedPayload) -> [String: Double] {
        switch property {
        case .size:
            ["width": payload.a, "height": payload.b]
        case .frame:
            ["x": payload.a, "y": payload.b, "width": payload.c, "height": payload.d]
        case .origin:
            ["x": payload.a, "y": payload.b]
        case .safeAreaInsets:
            ["top": payload.a, "leading": payload.b, "bottom": payload.c, "trailing": payload.d]
        }
    }
}
