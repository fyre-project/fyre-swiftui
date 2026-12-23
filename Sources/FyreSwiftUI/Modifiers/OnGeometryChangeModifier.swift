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

private struct OnGeometryChangeModifierBody<Content: View>: View {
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
        let nodeID = events.nodeID
        content
            .onGeometryChange(for: ThrottledEventSender.Report?.self) { [property] proxy in
                nodeID.map { .init(nodeID: $0, detail: property.detail(of: proxy)) }
            } action: { report in
                if let report { send(eventName, report) }
            }
            .onDisappear { events.cancel() }
    }
}

private extension GeometryProperty {
    /// Rounded to half points, so that the layout cannot send an event for a change that nobody sees.
    func detail(of proxy: GeometryProxy) -> [String: Double] {
        let detail: [String: CGFloat]
        switch self {
        case .size:
            detail = ["width": proxy.size.width, "height": proxy.size.height]
        case .frame:
            let frame = proxy.frame(in: .global)
            detail = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        case .origin:
            let origin = proxy.frame(in: .global).origin
            detail = ["x": origin.x, "y": origin.y]
        case .safeAreaInsets:
            let insets = proxy.safeAreaInsets
            detail = ["top": insets.top, "leading": insets.leading, "bottom": insets.bottom, "trailing": insets.trailing]
        }
        return detail.mapValues { $0.isFinite ? (Double($0) * 2).rounded() / 2 : 0 }
    }
}
