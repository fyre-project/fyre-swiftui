import SwiftUI
import FyreBridge

/// Hands a slot of the page to a modifier of SwiftUI. The slot keeps its node and the session,
/// also where SwiftUI shows it elsewhere, such as on another screen.
struct FyreSlotModifier: ViewModifier {
    let slot: ViewReference
    /// Puts what the slot shows into the modifier of SwiftUI.
    let apply: @MainActor (Content, AnyView) -> AnyView

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    func body(content: Content) -> some View {
        apply(content, shown)
    }

    private var shown: AnyView {
        let node = node ?? fyreContext.node
        guard let node, let session = session ?? fyreContext.session else { return AnyView(slot) }
        return AnyView(
            slot
                .fyreSessionEnvironment(session, namespace: fyreContext.namespace)
                .environment(node)
                .environment(\.fyreContext, fyreContext.withNode(node))
        )
    }
}

extension ModifierCall {
    /// The slot that the argument `label` names, such as `content: :menu`.
    func slot(_ label: String, modifier: String) throws -> ViewReference {
        guard let slot: ViewReference = try parseOptionalArgument(named: label, modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label)
        }
        return slot
    }
}
