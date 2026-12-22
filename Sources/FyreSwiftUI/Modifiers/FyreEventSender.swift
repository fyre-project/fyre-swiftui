import SwiftUI

/// Sends the events of a modifier from the element that has it.
///
/// Read `send` in `body`, so that the closure holds the element and does not read the environment later.
@MainActor
struct FyreEventSender: DynamicProperty {
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// Does nothing on a frozen snapshot of a screen.
    var send: @MainActor (_ name: String, _ detail: [String: Any]) -> Void {
        let node = node ?? fyreContext.node
        let session = session ?? fyreContext.session
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        return { name, detail in
            guard !isFrozen, let node, let session else { return }
            session.dispatchCustomEvent(node.id, name: name, detail: detail)
        }
    }
}
