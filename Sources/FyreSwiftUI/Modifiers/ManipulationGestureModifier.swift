import SwiftUI

#if os(visionOS)

/// A view that moves another one, which has `manipulable(using:)` with the same name:
/// `manipulationGesture(updating: handle)`. It takes `coordinateSpace:`, `operations:`, `inertia:`,
/// `isEnabled:` and `onChanged:` as `manipulable` does.
@available(visionOS 26.0, *)
public enum ManipulationGestureModifier: Sendable {
    case manipulationGesture(
        updating: String, coordinateSpace: ParsedCoordinateSpace, operations: Manipulable.Operation.Set,
        inertia: Manipulable.Inertia, isEnabled: Bool, onChanged: String?
    )
}

@available(visionOS 26.0, *)
extension ManipulationGestureModifier: RuntimeViewModifier {
    public static var baseName: String { "manipulationGesture" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ManipulationGestureModifier"
        try syntax.validateArguments(
            allowedLabels: ManipulationOptions.labels.union(["updating"]), maxUnlabeled: 0, modifier: modifier
        )
        let name = try ManipulationOptions.name("updating", syntax: syntax, modifier: modifier)
        let options = try ManipulationOptions(syntax: syntax, modifier: modifier)
        self = .manipulationGesture(
            updating: name, coordinateSpace: options.coordinateSpace, operations: options.operations,
            inertia: options.inertia, isEnabled: options.isEnabled, onChanged: options.onChanged
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .manipulationGesture(let name, let coordinateSpace, let operations, let inertia, let isEnabled, let onChanged):
            ManipulationGestureBody(
                name: name, coordinateSpace: coordinateSpace, operations: operations, inertia: inertia,
                isEnabled: isEnabled, eventName: onChanged, content: content
            )
        }
    }
}

@available(visionOS 26.0, *)
private struct ManipulationGestureBody<Content: View>: View {
    let name: String
    let coordinateSpace: ParsedCoordinateSpace
    let operations: Manipulable.Operation.Set
    let inertia: Manipulable.Inertia
    let isEnabled: Bool
    let eventName: String?
    let content: Content

    private let events = FyreEventSender(isFromUser: true)
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @State private var state = Manipulable.GestureState()
    @State private var last: String?

    var body: some View {
        let send = events.send
        content
            .manipulationGesture(
                updating: $state, coordinateSpace: coordinateSpace, operations: operations, inertia: inertia,
                isEnabled: isEnabled
            ) { event in
                let detail = ManipulationOptions.detail(event)
                guard let eventName, let phase = detail["phase"] as? String, phase != last else { return }
                last = phase
                send(eventName, detail)
            }
            .onEveryChange(of: state.transform) { session?.manipulations[name] = state }
            .onEveryChange(of: state.isActive) { session?.manipulations[name] = state }
    }
}
#endif
