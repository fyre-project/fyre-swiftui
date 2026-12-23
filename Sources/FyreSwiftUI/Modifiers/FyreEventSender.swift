import SwiftUI

/// Sends the events of a modifier from the element that has it.
///
/// Read `send` in `body`, so that the closure holds the element and does not read the environment later.
@MainActor
struct FyreEventSender: DynamicProperty {
    /// Whether a tap, a gesture or a key causes the events. Reports, such as of a drag over an element, are not.
    let isFromUser: Bool

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    init(isFromUser: Bool) {
        self.isFromUser = isFromUser
    }

    /// Whether there is nothing to send to, as on a frozen snapshot of a screen. Read it in `body`.
    var isMuted: Bool {
        isFrozenSnapshot || fyreContext.isFrozenSnapshot
            || (node ?? fyreContext.node) == nil || (session ?? fyreContext.session) == nil
    }

    /// Does nothing on a frozen snapshot of a screen.
    var send: @MainActor (_ name: String, _ detail: [String: Any]) -> Void {
        let node = node ?? fyreContext.node
        let session = session ?? fyreContext.session
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        return { [isFromUser] name, detail in
            guard !isFrozen, let node, let session else { return }
            session.dispatchCustomEvent(node.id, name: name, detail: detail, isFromUser: isFromUser)
        }
    }
}
