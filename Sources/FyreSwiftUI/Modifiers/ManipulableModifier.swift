import SwiftUI

#if os(visionOS)

/// Lets people pick a view up, turn it and scale it: `manipulable()`, with `coordinateSpace:`, `operations:`,
/// `inertia:`, `isEnabled:` and `onChanged: manipulated`. `manipulable(using: handle)` moves the view with the
/// `manipulationGesture(updating: handle)` of another view.
///
/// The event of `onChanged` has the `phase`, the `translation`, the `scale` and the `rotation`. The page gets
/// one for each new phase, not for each movement.
@available(visionOS 26.0, *)
public enum ManipulableModifier: Sendable {
    case manipulable(
        coordinateSpace: ParsedCoordinateSpace, operations: Manipulable.Operation.Set, inertia: Manipulable.Inertia,
        isEnabled: Bool, onChanged: String?
    )
    case manipulableUsing(name: String)
}

@available(visionOS 26.0, *)
extension ManipulableModifier: RuntimeViewModifier {
    public static var baseName: String { "manipulable" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ManipulableModifier"
        if syntax.argument(named: "using") != nil {
            try syntax.validateArguments(allowedLabels: ["using"], maxUnlabeled: 0, modifier: modifier)
            let name = try ManipulationOptions.name("using", syntax: syntax, modifier: modifier)
            self = .manipulableUsing(name: name)
            return
        }
        try syntax.validateArguments(allowedLabels: ManipulationOptions.labels, maxUnlabeled: 0, modifier: modifier)
        let options = try ManipulationOptions(syntax: syntax, modifier: modifier)
        self = .manipulable(
            coordinateSpace: options.coordinateSpace, operations: options.operations, inertia: options.inertia,
            isEnabled: options.isEnabled, onChanged: options.onChanged
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .manipulable(let coordinateSpace, let operations, let inertia, let isEnabled, let onChanged):
            ManipulableBody(
                coordinateSpace: coordinateSpace, operations: operations, inertia: inertia, isEnabled: isEnabled,
                eventName: onChanged, content: content
            )
        case .manipulableUsing(let name):
            ManipulableUsingBody(name: name, content: content)
        }
    }
}

@available(visionOS 26.0, *)
private struct ManipulableBody<Content: View>: View {
    let coordinateSpace: ParsedCoordinateSpace
    let operations: Manipulable.Operation.Set
    let inertia: Manipulable.Inertia
    let isEnabled: Bool
    let eventName: String?
    let content: Content

    private let events = FyreEventSender(isFromUser: true)
    @State private var last: String?

    var body: some View {
        let send = events.send
        content.manipulable(
            coordinateSpace: coordinateSpace, operations: operations, inertia: inertia, isEnabled: isEnabled
        ) { event in
            let detail = ManipulationOptions.detail(event)
            guard let eventName, let phase = detail["phase"] as? String, phase != last else { return }
            last = phase
            send(eventName, detail)
        }
    }
}

@available(visionOS 26.0, *)
private struct ManipulableUsingBody<Content: View>: View {
    let name: String
    let content: Content

    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    var body: some View {
        content.manipulable(using: session?.manipulations[name] ?? Manipulable.GestureState())
    }
}
#endif
