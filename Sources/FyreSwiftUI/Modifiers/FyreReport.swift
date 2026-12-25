import FyreBridge
import SwiftUI

/// What the page has to hear about an element, such as that it is on the screen.
///
/// When the user comes back to a page, its elements can have new nodes, and the page behind them has not heard anything
/// yet. So it is told again. While the page is frozen, this waits.
@MainActor
final class FyreReport<Value: Equatable & Sendable> {
    private var value: Value?
    private var told: (nodeID: FyreNodeID, value: Value)?

    /// Notes something new. After `nil`, the page hears the next value even if it is the same as before.
    func note(_ value: Value?) {
        self.value = value
        if value == nil { told = nil }
    }

    /// Runs `send` if the page does not know the value yet.
    func tell(_ node: FyreNode?, isFrozen: Bool, send: (Value) -> Void) {
        guard !isFrozen, let node, let value, told?.nodeID != node.id || told?.value != value else { return }
        told = (node.id, value)
        send(value)
    }
}

extension View {
    /// Runs `action` when the element of `node` appears, and again whenever `id` changes.
    @MainActor
    func onAppear<ID: Equatable & Sendable>(
        of node: FyreNode?,
        id: ID,
        isFrozen: Bool,
        perform action: @escaping () -> Void
    ) -> some View {
        modifier(FyreAppearance(node: node, id: id, isFrozen: isFrozen, action: action))
    }

    /// Runs `action` when the page can be used again, or when the element has got another node.
    @MainActor
    func onReturn(to node: FyreNode?, isFrozen: Bool, perform action: @escaping () -> Void) -> some View {
        onEveryChange(of: isFrozen ? nil : node?.id) { _, nodeID in
            if nodeID != nil { action() }
        }
    }
}

private struct FyreAppearance<ID: Equatable & Sendable>: ViewModifier {
    let node: FyreNode?
    let id: ID
    let isFrozen: Bool
    let action: () -> Void

    @State private var report = FyreReport<ID>()
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                isShown = true
                tell()
            }
            .onDisappear {
                isShown = false
                report.note(nil)
            }
            .onEveryChange(of: id) { if isShown { tell() } }
            .onReturn(to: node, isFrozen: isFrozen) { if isShown { tell() } }
    }

    private func tell() {
        report.note(id)
        report.tell(node, isFrozen: isFrozen) { _ in action() }
    }
}
