import FyreBridge

/// The elements that the user has pulled down. Each one has a spinner until the page has the new data (client-spec 4.2).
@MainActor
final class FyreRefreshes {
    /// The spinner goes when nobody holds this any more.
    private final class Refresh {
        let nodeID: FyreNodeID
        /// Whether no script says how long it takes.
        var isUpToClient: Bool
        /// Whether something in the element has changed since the pull, or the time for that is over.
        var canEnd = false
        private let spinner: AsyncStream<Never>.Continuation

        init(nodeID: FyreNodeID, isUpToClient: Bool, spinner: AsyncStream<Never>.Continuation) {
            (self.nodeID, self.isUpToClient, self.spinner) = (nodeID, isUpToClient, spinner)
        }

        deinit { spinner.finish() }
    }

    private var running: [Refresh] = []

    /// The user has pulled an element down. What comes back ends when the spinner has to go.
    func begin(
        on nodeID: FyreNodeID, isUpToClient: Bool, sleep: @escaping @MainActor (Duration) async -> Void
    ) -> AsyncStream<Never> {
        let (stream, spinner) = AsyncStream<Never>.makeStream()
        let refresh = Refresh(nodeID: nodeID, isUpToClient: isUpToClient, spinner: spinner)
        running.append(refresh)
        Task { [weak self, weak refresh] in
            await sleep(.milliseconds(1500))
            refresh?.canEnd = true
            self?.removeEnded()
        }
        return stream
    }

    /// The page is done with the `refresh` of an element. With `hasWaited`, a script has said how long that takes.
    func pageIsDone(with nodeID: FyreNodeID, hasWaited: Bool) {
        // One element can contain several views to pull. Without a promise, the page is done at once, so this is about the last pull.
        let isMeant = { (refresh: Refresh) in refresh.nodeID == nodeID && !refresh.isUpToClient }
        guard let index = hasWaited ? running.firstIndex(where: isMeant) : running.lastIndex(where: isMeant) else { return }
        running[index].isUpToClient = true
        if hasWaited { running[index].canEnd = true }
        removeEnded()
    }

    /// The elements with a spinner in which `commit` changes something. The store must not have applied it yet, because an element that goes
    /// has no parent afterwards.
    func elements(changedBy commit: RenderCommit, in store: FyreNodeStore) -> Set<FyreNodeID> {
        guard !running.isEmpty else { return [] }
        let elements = Set(running.map(\.nodeID))
        guard !commit.isFullCopy else { return elements }
        var changed: Set<FyreNodeID> = []
        for op in commit.ops where changed != elements {
            var node = op.changedNodeID.flatMap(store.node(for:))
            while let current = node {
                if elements.contains(current.id) { changed.insert(current.id) }
                node = current.parent
            }
        }
        return changed
    }

    func noteChange(in elements: Set<FyreNodeID>) {
        guard !elements.isEmpty else { return }
        for refresh in running where elements.contains(refresh.nodeID) { refresh.canEnd = true }
        removeEnded()
    }

    /// The tab closes.
    func endAll() { running = [] }

    private func removeEnded() { running.removeAll { $0.isUpToClient && $0.canEnd } }
}

private extension RenderOp {
    /// The element that this changes. Nobody pulls an element down for any of the others, such as a focus or a scroll position.
    var changedNodeID: FyreNodeID? {
        switch self {
        case .insertSubtree(let nodeID, _, _), .removeNode(let nodeID), .setAttribute(let nodeID, _, _), .removeAttribute(let nodeID, _),
             .setText(let nodeID, _), .setControlState(let nodeID, _, _), .setResolvedStyles(let nodeID, _), .setInternedStyles(let nodeID, _):
            nodeID
        case .resetDocument, .setFocus, .setInteractionStates, .scrollTo, .scrollIntoView, .setPreparedModifiers:
            nil
        }
    }
}
