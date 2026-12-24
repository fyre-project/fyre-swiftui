import Observation

/// What the engine says about a control of a form whose value is wrong (client-spec 4.5).
@MainActor
@Observable
final class FyreWrongValue {
    let message: String
    /// Whether the message is on the screen.
    var isOnScreen = false
    /// Until the view of the control has taken the focus.
    @ObservationIgnored var wantsFocus = true

    init(message: String) {
        self.message = message
    }
}
