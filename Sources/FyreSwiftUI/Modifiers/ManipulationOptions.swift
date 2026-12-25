import SwiftUI
import Spatial

#if os(visionOS)

/// What `manipulable` and `manipulationGesture` both take: `coordinateSpace:`, `operations:`, `inertia:`,
/// `isEnabled:` and `onChanged:`, the name of an event.
@available(visionOS 26.0, *)
struct ManipulationOptions: Sendable {
    static let labels: Set<String> = ["coordinateSpace", "operations", "inertia", "isEnabled", "onChanged"]

    var coordinateSpace: ParsedCoordinateSpace
    var operations: Manipulable.Operation.Set
    var inertia: Manipulable.Inertia
    var isEnabled: Bool
    var onChanged: String?

    init(syntax: ModifierCall, modifier: String) throws {
        coordinateSpace = try syntax.parseDefaultArgument(named: "coordinateSpace", default: .local, modifier: modifier)
        operations = try syntax.parseDefaultArgument(named: "operations", default: .all, modifier: modifier)
        inertia = try syntax.parseDefaultArgument(named: "inertia", default: .medium, modifier: modifier)
        isEnabled = try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: modifier)
        onChanged = try syntax.argument(named: "onChanged").map {
            try FyreEventName($0, modifier: modifier).rawValue
        }
    }

    /// The name that the gesture and the view it moves share.
    static func name(_ label: String, syntax: ModifierCall, modifier: String) throws -> String {
        guard let expression = syntax.argument(named: label)?.expression else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label)
        }
        guard let name = expression.identifierName ?? String(syntax: expression) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: label, reason: "expected a name")
        }
        return name
    }

    /// The `phase` of the event, and where the view has been moved, turned and scaled to.
    static func detail(_ event: Manipulable.Event) -> [String: Any] {
        var detail: [String: Any] = [:]
        switch event.phase {
        case .active: detail["phase"] = "active"
        case .ended: detail["phase"] = "ended"
        case .failed: detail["phase"] = "failed"
        @unknown default: detail["phase"] = "unknown"
        }
        guard let transform = event.value?.transform else { return detail }
        let move = transform.translation
        let scale = transform.scale
        detail["translation"] = ["x": move.x, "y": move.y, "z": move.z]
        detail["scale"] = ["width": scale.width, "height": scale.height, "depth": scale.depth]
        if let rotation = transform.rotation {
            let axis = rotation.axis
            detail["rotation"] = ["angle": rotation.angle.degrees, "x": axis.x, "y": axis.y, "z": axis.z]
        }
        return detail
    }
}

/// The states of the manipulation gestures of a page, by the name that the page gives them. A gesture on one
/// view moves another one through it.
@MainActor
@Observable
final class FyreManipulations {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private var states: [String: any Sendable] = [:]

    @available(visionOS 26.0, *)
    subscript(name: String) -> Manipulable.GestureState {
        get { states[name] as? Manipulable.GestureState ?? Manipulable.GestureState() }
        set { states[name] = newValue }
    }
}
#endif
