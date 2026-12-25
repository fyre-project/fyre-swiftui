import SwiftUI
import FyreBridge

/// Modifier for handling tap gestures on views.
///
/// With `coordinateSpace:` or `inputKinds:`, as in `onTapGesture(coordinateSpace: .global)`, the event says where the
/// tap was.
public enum OnTapGestureModifier: @unchecked Sendable {
    case onTapGesture(count: Int, perform: String)
    /// `inputKinds` is the raw value of `GestureInputKinds`, which OS 27 has.
    case placed(count: Int, space: ParsedCoordinateSpace, inputKinds: Int8?, perform: String)
}

extension OnTapGestureModifier: RuntimeViewModifier {
    public static var baseName: String { "onTapGesture" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnTapGestureModifier"
        try syntax.validateArguments(
            allowedLabels: ["count", "coordinateSpace", "inputKinds", "perform"], maxUnlabeled: 0, modifier: modifier
        )
        let count: Int = try syntax.parseDefaultArgument(named: "count", default: 1, modifier: modifier)
        guard count > 0 else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "count", reason: "count must be > 0")
        }

        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "tap"

        let space: ParsedCoordinateSpace = try syntax.parseDefaultArgument(
            named: "coordinateSpace", default: .local, modifier: modifier
        )
        let inputKinds = try syntax.inputKinds(modifier: modifier)
        guard syntax.argument(named: "coordinateSpace") != nil || inputKinds != nil else {
            self = .onTapGesture(count: count, perform: perform)
            return
        }
        #if os(tvOS)
        // Apple TV only has the form with `inputKinds`.
        guard #available(tvOS 27.0, *) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "coordinateSpace", reason: "needs tvOS 27")
        }
        self = .placed(count: count, space: space, inputKinds: inputKinds ?? GestureInputKinds.all.rawValue, perform: perform)
        #else
        self = .placed(count: count, space: space, inputKinds: inputKinds, perform: perform)
        #endif
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onTapGesture(let count, let perform):
            OnTapGestureModifierBody(count: max(1, count), eventName: perform, content: _content)
        case .placed(let count, let space, let inputKinds, let perform):
            PlacedTapBody(count: max(1, count), space: space, inputKinds: inputKinds, eventName: perform, content: _content)
        }
    }
}

private struct OnTapGestureModifierBody<Content: View>: View {
    let count: Int
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        content.onTapGesture(count: count) { send(eventName, ["count": count]) }
    }
}

private struct PlacedTapBody<Content: View>: View {
    let count: Int
    let space: ParsedCoordinateSpace
    let inputKinds: Int8?
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        let tapped = { (location: CGPoint) in
            send(eventName, ["count": count, "location": ["x": Double(location.x), "y": Double(location.y)]])
        }
        if let inputKinds, #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            content.onTapGesture(
                count: count, coordinateSpace: space, inputKinds: GestureInputKinds(rawValue: inputKinds), perform: tapped
            )
        } else {
            #if os(tvOS)
            content
            #else
            content.onTapGesture(count: count, coordinateSpace: space, perform: tapped)
            #endif
        }
    }
}
