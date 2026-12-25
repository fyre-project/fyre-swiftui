import FyreSwiftUI

/// The diagnostics that `body` causes.
@MainActor
public func captureDiagnostics(
    during body: @MainActor () async throws -> Void
) async rethrows -> [FyreDiagnosticEvent] {
    var events: [FyreDiagnosticEvent] = []
    let token = FyreDiagnostics.addObserver { events.append($0) }
    defer { FyreDiagnostics.removeObserver(token) }
    try await body()
    // A diagnostic from a view's body arrives in a task of its own. This one starts later, so it ends later.
    await Task { @MainActor in }.value
    return events
}
