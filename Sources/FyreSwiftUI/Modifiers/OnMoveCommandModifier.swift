import SwiftUI

#if os(macOS) || os(tvOS)

/// Tells the page when the user presses an arrow key, or a direction of the remote: `onMoveCommand(perform: moved)`.
///
/// The event has the `direction`: `up`, `down`, `left` or `right`.
enum OnMoveCommandModifier: Sendable {
    case onMoveCommand(perform: String)
}

extension OnMoveCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onMoveCommand" }

    init(syntax: ModifierCall) throws {
        let modifier = "OnMoveCommandModifier"
        try syntax.validateArguments(allowedLabels: ["perform"], modifier: modifier)
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "moveCommand"
        self = .onMoveCommand(perform: perform)
    }

    func body(content: Content) -> some View {
        switch self {
        case .onMoveCommand(let perform):
            OnMoveCommandBody(eventName: perform, content: content)
        }
    }
}

private struct OnMoveCommandBody<Content: View>: View {
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true, isPress: false)

    var body: some View {
        let send = events.send, hears = events.hearsKeys
        content.onMoveCommand { direction in
            if hears() { send(eventName, ["direction": String(describing: direction)]) }
        }
    }
}
#endif
