import Foundation
import Observation
import os
import FyreBridge

/// Owns the authoritative, reactive ``FyreNode`` tree for a single tab session
/// and applies atomic ``RenderCommit`` batches from the engine.
@Observable
@MainActor
public final class FyreNodeStore {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "NodeStore")

    /// Result of applying a ``RenderCommit`` batch.
    public enum ApplyResult: Sendable, Equatable {
        /// All operations in the commit were validated and applied atomically.
        case applied
        /// Commit repeated the exact `lastSequence` and was ignored idempotently without mutation.
        case ignoredDuplicate
        /// Commit sequence was zero, non-contiguous, or a stale `.resetDocument` replay.
        case sequenceGap(expected: UInt64, received: UInt64)
        /// One or more operations in the commit violated tree invariants (duplicate node ID,
        /// live-tree ID collision, or ancestor cycle); the entire batch was rolled back with
        /// zero live mutation.
        case invalidBatch(reason: String)
    }

    /// The current document root node, if loaded.
    public private(set) var root: FyreNode?

    /// The sequence number of the last successfully applied commit.
    public private(set) var lastSequence: UInt64 = 0

    /// The currently focused node identifier, if any.
    public private(set) var focusedNodeID: FyreNodeID?

    /// Observable total number of live nodes indexed in this store.
    public private(set) var nodeCount: Int = 0

    /// Indexed `<NavigationStack>` element nodes in document pre-order so views can
    /// locate live stacks in O(K) without traversing the full DOM tree.
    public private(set) var navigationStackNodes: [FyreNode] = []

    /// Optional geometry snapshot kept in sync on document reset and subtree removal.
    @ObservationIgnored
    public weak var geometry: GeometrySnapshot?

    @ObservationIgnored
    private var nodesByID: [FyreNodeID: FyreNode] = [:]

    @ObservationIgnored
    private var paintOrderDirty: Bool = false

    /// Whether the user is composing a word with an input method (IME) in this text control.
    @ObservationIgnored
    var isComposing: (FyreNodeID) -> Bool = { _ in false }

    /// New values that wait until that word is finished.
    @ObservationIgnored
    private(set) var waitingValues: [FyreNodeID: (state: FyreControlState, revision: UInt64)] = [:]

    public init(geometry: GeometrySnapshot? = nil) {
        self.geometry = geometry
    }

    /// Looks up a live ``FyreNode`` in O(1) time by its engine-assigned identifier.
    public func node(for id: FyreNodeID) -> FyreNode? {
        nodesByID[id]
    }

    /// Resolves a live `<NavigationStack>` node from the indexed list without full-tree DFS.
    ///
    /// - When `preferredID` is non-empty (after trimming whitespace), returns the first
    ///   `<NavigationStack>` whose trimmed explicit `id` matches `preferredID`, falling back
    ///   only to an anonymous `<NavigationStack>` (never one declaring a different `id`).
    /// - When `preferredID` is `nil` or empty, returns the first `<NavigationStack>` in document order.
    public func navigationStackNode(id preferredID: String? = nil) -> FyreNode? {
        let stacks = navigationStackNodes
        guard !stacks.isEmpty else { return nil }
        let normalizedPreferred = preferredID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let preferred = normalizedPreferred, !preferred.isEmpty {
            if let exactMatch = stacks.first(where: {
                $0.explicitID?.trimmingCharacters(in: .whitespacesAndNewlines) == preferred
            }) {
                return exactMatch
            }
            return stacks.first(where: {
                let trimmed = $0.explicitID?.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed == nil || trimmed?.isEmpty == true
            })
        }
        return stacks.first
    }

    /// Computes the next expected non-zero commit sequence (wrapping `UInt64.max -> 1`).
    static func nextSequence(after seq: UInt64) -> UInt64 {
        seq == UInt64.max ? 1 : seq &+ 1
    }

    /// Returns whether `received` is a valid, strictly newer sequence than `last` on the
    /// non-zero modular ring `1...UInt64.max` (rejecting `0`).
    static func isFreshResetSequence(_ received: UInt64, after last: UInt64) -> Bool {
        guard received != 0 else { return false }
        guard last != 0 else { return true }
        guard received != last else { return false }
        let forwardDistance: UInt64
        if received > last {
            forwardDistance = received - last
        } else {
            forwardDistance = (UInt64.max - last) &+ received
        }
        return forwardDistance < (UInt64.max / 2)
    }

    /// Applies all operations in `commit` atomically on the main actor.
    ///
    /// - Rejects reserved `sequence == 0` with `.sequenceGap` and zero mutation.
    /// - Ignores duplicate `sequence == lastSequence` idempotently with `.ignoredDuplicate`.
    /// - Enforces monotonic non-zero sequence continuity (`commit.sequence == nextSequence(after: lastSequence)`,
    ///   wrapping `UInt64.max -> 1`), unless the first operation in `commit.ops` is `.resetDocument`
    ///   with a wrap-aware newer non-zero sequence.
    /// - Stages and validates every operation in `commit.ops` BEFORE mutating any live node:
    ///   intra-subtree duplicate IDs, live-tree ID collisions, and ancestor cycles abort the
    ///   entire commit atomically with `.invalidBatch` and zero state mutation.
    @discardableResult
    public func apply(_ commit: RenderCommit) -> ApplyResult {
        let signpost = FyreSignposts.beginInterval("ApplyCommit")
        defer { FyreSignposts.endInterval("ApplyCommit", signpost) }

        let startsWithReset: Bool
        if case .resetDocument = commit.ops.first {
            startsWithReset = true
        } else {
            startsWithReset = false
        }

        let expectedSequence = Self.nextSequence(after: lastSequence)
        guard commit.sequence != 0 else {
            Self.logger.warning(
                "RenderCommit with reserved sequence 0 rejected: expected \(expectedSequence)"
            )
            return .sequenceGap(expected: expectedSequence, received: 0)
        }

        if lastSequence != 0 && commit.sequence == lastSequence {
            Self.logger.debug(
                "Duplicate RenderCommit sequence \(commit.sequence) ignored idempotently"
            )
            return .ignoredDuplicate
        }

        if startsWithReset {
            if !Self.isFreshResetSequence(commit.sequence, after: lastSequence) {
                Self.logger.warning(
                    "Stale resetDocument RenderCommit rejected: lastSequence \(self.lastSequence), received \(commit.sequence)"
                )
                return .sequenceGap(expected: expectedSequence, received: commit.sequence)
            }
        } else if commit.sequence != expectedSequence {
            Self.logger.warning(
                "RenderCommit sequence gap: expected \(expectedSequence), received \(commit.sequence)"
            )
            return .sequenceGap(expected: expectedSequence, received: commit.sequence)
        }

        if let validationFailure = validateCommitAtomically(commit) {
            Self.logger.warning(
                "RenderCommit sequence \(commit.sequence) rejected atomically: \(validationFailure, privacy: .public)"
            )
            return .invalidBatch(reason: validationFailure)
        }

        var index = 0
        let count = commit.ops.count
        while index < count {
            if case .removeNode = commit.ops[index],
               index + 1 < count,
               case .removeNode = commit.ops[index + 1]
            {
                var batchIDs: [FyreNodeID] = []
                while index < count, case .removeNode(let nodeID) = commit.ops[index] {
                    batchIDs.append(nodeID)
                    index += 1
                }
                detachAndEvictBatch(batchIDs)
            } else {
                applyOp(commit.ops[index], styleTable: commit.styleTable)
                index += 1
            }
        }

        lastSequence = commit.sequence
        return .applied
    }

    /// Pre-validates structural invariants across every operation in `commit.ops` before any
    /// live node is mutated, guaranteeing all-or-nothing batch atomicity.
    private func validateCommitAtomically(_ commit: RenderCommit) -> String? {
        var stagedReset = false
        var stagedAdded: Set<FyreNodeID> = []
        var stagedRemoved: Set<FyreNodeID> = []
        var stagedParents: [FyreNodeID: FyreNodeID?] = [:]
        var stagedChildren: [FyreNodeID: [FyreNodeID]] = [:]

        func exists(_ id: FyreNodeID) -> Bool {
            if stagedAdded.contains(id) { return true }
            if stagedReset || stagedRemoved.contains(id) { return false }
            return nodesByID[id] != nil
        }

        func parentOf(_ id: FyreNodeID) -> FyreNodeID? {
            if let entry = stagedParents[id] { return entry }
            if stagedReset || stagedRemoved.contains(id) { return nil }
            return nodesByID[id]?.parent?.id
        }

        func removeStagedSubtree(_ rootID: FyreNodeID) {
            var stack: [FyreNodeID] = [rootID]
            while let current = stack.popLast() {
                if stagedAdded.remove(current) != nil {
                    stagedParents.removeValue(forKey: current)
                    if let kids = stagedChildren.removeValue(forKey: current), !kids.isEmpty {
                        stack.append(contentsOf: kids)
                    }
                    stagedRemoved.insert(current)
                } else if !stagedReset, stagedRemoved.insert(current).inserted, let live = nodesByID[current] {
                    stagedParents.removeValue(forKey: current)
                    if !live.rawChildren.isEmpty {
                        for child in live.rawChildren {
                            stack.append(child.id)
                        }
                    }
                }
            }
        }

        for op in commit.ops {
            switch op {
            case .resetDocument(let rootSubtree):
                var incomingIDs: Set<FyreNodeID> = []
                var parents: [FyreNodeID: FyreNodeID?] = [rootSubtree.id: nil]
                var childrenMap: [FyreNodeID: [FyreNodeID]] = [:]
                var stack: [FyreSubtreeNode] = [rootSubtree]
                while let current = stack.popLast() {
                    guard incomingIDs.insert(current.id).inserted else {
                        return "duplicate node ID \(current.id) inside resetDocument"
                    }
                    let kids = current.children
                    if !kids.isEmpty {
                        var childIDs: [FyreNodeID] = []
                        childIDs.reserveCapacity(kids.count)
                        for child in kids {
                            childIDs.append(child.id)
                            parents[child.id] = current.id
                            stack.append(child)
                        }
                        childrenMap[current.id] = childIDs
                    }
                }
                stagedReset = true
                stagedRemoved.removeAll(keepingCapacity: true)
                stagedAdded = incomingIDs
                stagedParents = parents
                stagedChildren = childrenMap

            case .insertSubtree(let parentID, _, let subtree):
                guard exists(parentID) else {
                    continue
                }
                var subtreeIDs: Set<FyreNodeID> = []
                var newParents: [FyreNodeID: FyreNodeID?] = [subtree.id: parentID]
                var newChildren: [FyreNodeID: [FyreNodeID]] = [:]
                var stack: [FyreSubtreeNode] = [subtree]
                while let current = stack.popLast() {
                    guard subtreeIDs.insert(current.id).inserted else {
                        return "duplicate node ID \(current.id) inside insertSubtree"
                    }
                    if exists(current.id) {
                        return "node ID \(current.id) collides with an existing live node"
                    }
                    let kids = current.children
                    if !kids.isEmpty {
                        var childIDs: [FyreNodeID] = []
                        childIDs.reserveCapacity(kids.count)
                        for child in kids {
                            childIDs.append(child.id)
                            newParents[child.id] = current.id
                            stack.append(child)
                        }
                        newChildren[current.id] = childIDs
                    }
                }
                var ancestor: FyreNodeID? = parentID
                var visitedAncestors = 0
                while let currentAncestor = ancestor {
                    if subtreeIDs.contains(currentAncestor) {
                        return "insertSubtree introduces an ancestor cycle on node \(currentAncestor)"
                    }
                    visitedAncestors += 1
                    if visitedAncestors > 100_000 {
                        return "ancestor cycle detected while validating insertSubtree"
                    }
                    ancestor = parentOf(currentAncestor)
                }
                for id in subtreeIDs {
                    stagedRemoved.remove(id)
                    stagedAdded.insert(id)
                }
                for (id, p) in newParents {
                    stagedParents[id] = p
                }
                for (id, kids) in newChildren {
                    stagedChildren[id] = kids
                }
                stagedChildren[parentID, default: []].append(subtree.id)

            case .removeNode(let nodeID):
                if exists(nodeID) {
                    removeStagedSubtree(nodeID)
                }

            default:
                break
            }
        }

        return nil
    }

    /// Clears all nodes, focus state, sequence tracking, and associated geometry.
    public func reset() {
        root?.unlinkSubtreeIteratively()
        nodesByID.removeAll(keepingCapacity: false)
        waitingValues.removeAll()
        if !navigationStackNodes.isEmpty {
            navigationStackNodes.removeAll(keepingCapacity: false)
        }
        paintOrderDirty = false
        syncNodeCount()
        geometry?.reset()
        if root != nil {
            root = nil
        }
        if focusedNodeID != nil {
            focusedNodeID = nil
        }
        if lastSequence != 0 {
            lastSequence = 0
        }
    }

    /// Recomputes iterative pre-order DFS `treePaintOrder` across the live document tree
    /// whenever structure changed, returning rendered nodes whose paint order shifted.
    @discardableResult
    func recomputePaintOrderIfNeeded() -> [FyreNode] {
        guard paintOrderDirty else { return [] }
        paintOrderDirty = false
        guard let root else { return [] }

        var shiftedRenderedNodes: [FyreNode] = []
        var stack: [FyreNode] = [root]
        var order = 0
        while let current = stack.popLast() {
            if current.treePaintOrder != order {
                current.treePaintOrder = order
                if current.lastReportedIsRendered {
                    shiftedRenderedNodes.append(current)
                }
            }
            order &+= 1
            if !current.rawChildren.isEmpty {
                for child in current.rawChildren.reversed() {
                    stack.append(child)
                }
            }
        }
        return shiftedRenderedNodes
    }

    /// Reclaims excess hash-table buffer capacity after large tree shrinks or memory pressure.
    public func shrinkIfNeeded() {
        guard nodesByID.capacity > max(64, nodesByID.count * 4) else { return }
        var compacted: [FyreNodeID: FyreNode] = [:]
        compacted.reserveCapacity(nodesByID.count)
        for (id, node) in nodesByID {
            compacted[id] = node
        }
        nodesByID = compacted
    }

    // MARK: - Individual Operation Application

    private enum InsertPosition {
        case prepend
        case afterSibling(FyreNodeID)
        case append
    }

    private func applyOp(_ op: RenderOp, styleTable: [String]) {
        switch op {
        case .resetDocument(let rootSubtree):
            // Validate ID uniqueness inside incoming root before tearing down current live state.
            var incomingIDs: Set<FyreNodeID> = []
            var validationStack: [FyreSubtreeNode] = [rootSubtree]
            while let current = validationStack.popLast() {
                guard incomingIDs.insert(current.id).inserted else {
                    Self.logger.warning(
                        "resetDocument ignored: duplicate node ID \(current.id) inside incoming document rooted at \(rootSubtree.id)"
                    )
                    return
                }
                let children = current.children
                if !children.isEmpty {
                    validationStack.append(contentsOf: children)
                }
            }

            let previous = nodesByID
            nodesByID.removeAll(keepingCapacity: true)
            if !navigationStackNodes.isEmpty {
                navigationStackNodes.removeAll(keepingCapacity: true)
            }

            let newRoot = makeTree(from: rootSubtree, keeping: previous)
            let resetSyncRev = FyreNode.allocateServerControlSyncRevision()
            registerSubtree(newRoot, serverSyncRevision: resetSyncRev)
            if root !== newRoot {
                root = newRoot
            }

            let removed = previous.values.filter { nodesByID[$0.id] !== $0 }
            for node in removed {
                _ = node.drainRawChildrenForEviction()
            }
            geometry?.removeNodes(removed.map(\.id))
            if let focusedNodeID, nodesByID[focusedNodeID] == nil {
                self.focusedNodeID = nil
            }
            paintOrderDirty = true
            shrinkIfNeeded()

        case .insertSubtree(let parentID, let previousSiblingID, let subtree):
            guard let parent = nodesByID[parentID] else {
                Self.logger.warning("insertSubtree ignored: missing parent \(parentID)")
                return
            }

            let insertPosition: InsertPosition
            if let previousSiblingID {
                let rawKids = parent.rawChildren
                if let last = rawKids.last, last.id == previousSiblingID {
                    insertPosition = .append
                } else if rawKids.contains(where: { $0.id == previousSiblingID }) {
                    insertPosition = .afterSibling(previousSiblingID)
                } else {
                    Self.logger.warning(
                        "insertSubtree: previousSiblingID \(previousSiblingID) not found under parent \(parentID); appending"
                    )
                    insertPosition = .append
                }
            } else {
                // `previousSiblingID == nil` inserts at index 0 (prepend).
                insertPosition = .prepend
            }

            let hadNavigationStacks = !navigationStackNodes.isEmpty
            let previousStackCount = navigationStackNodes.count
            let newNode = FyreNode(subtree: subtree, parent: parent)
            registerSubtree(newNode, serverSyncRevision: nil)

            switch insertPosition {
            case .prepend:
                parent.children.insert(newNode, at: 0)
            case .afterSibling(let anchorID):
                if parent.rawChildren.last?.id == anchorID {
                    parent.children.append(newNode)
                } else if let siblingIndex = parent.rawChildren.lastIndex(where: { $0.id == anchorID }) {
                    parent.children.insert(newNode, at: siblingIndex + 1)
                } else {
                    parent.children.append(newNode)
                }
            case .append:
                parent.children.append(newNode)
            }
            newNode.parent = parent
            paintOrderDirty = true

            if hadNavigationStacks && navigationStackNodes.count > previousStackCount {
                _ = recomputePaintOrderIfNeeded()
                navigationStackNodes.sort { $0.treePaintOrder < $1.treePaintOrder }
            }

        case .removeNode(let nodeID):
            guard let node = nodesByID[nodeID] else {
                return
            }
            detachAndEvictSubtree(node)

        case .setAttribute(let nodeID, let name, let value):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setAttribute ignored: missing node \(nodeID)")
                return
            }
            _ = node.setAttribute(name, value: value)
            syncNumericLimits(of: node, attribute: name)

        case .removeAttribute(let nodeID, let name):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("removeAttribute ignored: missing node \(nodeID)")
                return
            }
            _ = node.removeAttribute(name)
            syncNumericLimits(of: node, attribute: name)

        case .setText(let nodeID, let value):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setText ignored: missing node \(nodeID)")
                return
            }
            if node.textValue != value {
                node.textValue = value
            }

        case .setControlState(let nodeID, let state, let acknowledgedEditRevision):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setControlState ignored: missing node \(nodeID)")
                return
            }
            setControlState(state, acknowledging: acknowledgedEditRevision, for: node)

        case .setFocus(let nodeID):
            if let targetID = nodeID {
                guard nodesByID[targetID] != nil else {
                    Self.logger.debug("setFocus ignored: missing node \(targetID)")
                    return
                }
                if focusedNodeID != targetID {
                    focusedNodeID = targetID
                }
            } else if focusedNodeID != nil {
                focusedNodeID = nil
            }

        case .setInteractionStates(let nodeID, let states):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setInteractionStates ignored: missing node \(nodeID)")
                return
            }
            if node.interactionStates != states {
                node.interactionStates = states
            }

        case .scrollTo, .scrollIntoView:
            // Handled imperatively by FyreTabSession after all structural commit ops apply.
            break

        case .setResolvedStyles(let nodeID, let statements):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setResolvedStyles ignored: missing node \(nodeID)")
                return
            }
            if node.resolvedStyleStatements != statements {
                node.resolvedStyleStatements = statements
            }

        case .setInternedStyles(let nodeID, let indices):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("setInternedStyles ignored: missing node \(nodeID)")
                return
            }
            var resolved: [String] = []
            resolved.reserveCapacity(indices.count)
            for idx in indices {
                if idx >= 0 && idx < styleTable.count {
                    resolved.append(styleTable[idx])
                } else {
                    Self.logger.warning(
                        "setInternedStyles on node \(nodeID): out-of-bounds styleTable index \(idx) (table size \(styleTable.count)) — skipped"
                    )
                }
            }
            if node.resolvedStyleStatements != resolved {
                node.resolvedStyleStatements = resolved
            }
        }
    }

    // MARK: - Full Copies of the Page

    /// Builds the tree of a full copy. An element that the page still has keeps its node,
    /// and with it its view, its focus and the numbers of its edits.
    private func makeTree(from copy: FyreSubtreeNode, keeping previous: [FyreNodeID: FyreNode]) -> FyreNode {
        func makeNode(_ copy: FyreSubtreeNode, parent: FyreNode?) -> FyreNode {
            guard let node = previous[copy.id], node.kind == copy.kind, node.tagName == copy.tagName else {
                return FyreNode(withoutChildren: copy, parent: parent)
            }
            node.move(to: parent)
            update(node, from: copy)
            return node
        }

        let newRoot = makeNode(copy, parent: nil)
        var stack = [(node: newRoot, copies: copy.children)]
        while let (node, copies) = stack.popLast() {
            let children = copies.map { makeNode($0, parent: node) }
            if !node.rawChildren.elementsEqual(children, by: ===) {
                node.children = children
            }
            for (child, copy) in zip(children, copies) {
                stack.append((child, copy.children))
            }
        }
        return newRoot
    }

    private func update(_ node: FyreNode, from copy: FyreSubtreeNode) {
        if node.textValue != copy.textValue {
            node.textValue = copy.textValue
        }
        if node.attributes != copy.attributes {
            node.attributes = copy.attributes
        }
        if node.interactionStates != copy.interactionStates {
            node.interactionStates = copy.interactionStates
        }
        if node.resolvedStyleStatements != copy.resolvedStyleStatements {
            node.resolvedStyleStatements = copy.resolvedStyleStatements
        }
        // Until the engine has answered the newest edit, the value in the copy can be older than that.
        if node.acknowledgedEditRevision >= node.outboundEditRevision {
            setControlState(copy.controlState, acknowledging: node.outboundEditRevision, for: node)
        }
    }

    // MARK: - Values of Controls

    /// Takes over a value that the page has set by itself (`revision` 0), or that answers an edit.
    private func setControlState(_ state: FyreControlState, acknowledging revision: UInt64, for node: FyreNode) {
        guard revision == 0 || revision >= node.outboundEditRevision else { return }
        if isComposing(node.id) {
            if waitingValues.isEmpty { showWaitingValuesLater() }
            waitingValues[node.id] = (state, revision)
            return
        }
        waitingValues[node.id] = nil

        if revision != 0 {
            node.acknowledgedEditRevision = revision
        }
        var next = Self.sanitizedControlState(state)
        // The same text without a selection leaves the selection alone.
        if case .text(let text, nil, nil) = next, case .text(text, _, _) = node.controlState {
            next = node.controlState
        }
        if node.controlState != next {
            node.controlState = next
        }
        node.bumpServerControlSyncRevision()
    }

    /// Not every system tells when a word is finished, so this keeps asking.
    private func showWaitingValuesLater() {
        Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(50))
                self?.showWaitingValues()
            } while self?.waitingValues.isEmpty == false
        }
    }

    private func showWaitingValues() {
        for (nodeID, value) in waitingValues where !isComposing(nodeID) {
            waitingValues[nodeID] = nil
            if let node = nodesByID[nodeID] {
                setControlState(value.state, acknowledging: value.revision, for: node)
            }
        }
    }

    private static func sanitizedControlState(_ state: FyreControlState) -> FyreControlState {
        switch state {
        case .text(let value, let selectionStart, let selectionEnd):
            let bounds = sanitizedSelectionBounds(
                start: selectionStart,
                end: selectionEnd,
                textLength: value.utf16.count
            )
            return .text(value: value, selectionStart: bounds.start, selectionEnd: bounds.end)

        case .numeric(let value, let minVal, let maxVal, let stepVal):
            let safeValue = value.isFinite ? value : 0
            let safeStep = stepVal.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }
            let bounds = sanitizedNumericBounds(min: minVal, max: maxVal)
            return .numeric(value: safeValue, min: bounds.min, max: bounds.max, step: safeStep)

        default:
            return state
        }
    }

    private static func sanitizedSelectionBounds(
        start: Int?,
        end: Int?,
        textLength: Int
    ) -> (start: Int?, end: Int?) {
        if let start, !(0...textLength).contains(start) {
            return (nil, nil)
        }
        if let end, !(0...textLength).contains(end) {
            return (nil, nil)
        }
        if let start, let end, start > end {
            return (nil, nil)
        }
        return (start, end)
    }

    private static func sanitizedNumericBounds(
        min minVal: Double?,
        max maxVal: Double?
    ) -> (min: Double?, max: Double?) {
        let safeMin = minVal.flatMap { $0.isFinite ? $0 : nil }
        let safeMax = maxVal.flatMap { $0.isFinite ? $0 : nil }
        if let lo = safeMin, let hi = safeMax {
            let orderedLo = min(lo, hi)
            let orderedHi = max(lo, hi)
            guard (orderedHi - orderedLo).isFinite else {
                return (nil, nil)
            }
            return (orderedLo, orderedHi)
        }
        return (safeMin, safeMax)
    }

    /// The limits of a slider or stepper change with their attributes. Its value never comes from one.
    private func syncNumericLimits(of node: FyreNode, attribute name: String) {
        guard case .numeric(let value, var lower, var upper, var step) = node.controlState else { return }
        func number(_ names: String...) -> Double? {
            Self.parseFiniteDouble(names.lazy.compactMap { node.attributeValue(for: $0) }.first)
        }
        switch name {
        case "min", "lowerBound":
            lower = number(name, "lowerBound", "min")
        case "max", "upperBound":
            upper = number(name, "upperBound", "max")
        case "step":
            step = number(name)
        default:
            return
        }
        let updated = Self.sanitizedControlState(.numeric(value: value, min: lower, max: upper, step: step))
        if node.controlState != updated {
            node.controlState = updated
        }
    }

    private static func parseFiniteDouble(_ raw: String?) -> Double? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.contains("x"),
              !trimmed.contains("X"),
              let parsed = Double(trimmed),
              parsed.isFinite
        else {
            return nil
        }
        return parsed
    }

    // MARK: - Iterative Subtree Registration & Eviction

    private func registerSubtree(_ rootNode: FyreNode, serverSyncRevision: UInt64?) {
        var discoveredStacks: [FyreNode] = []
        var stack: [FyreNode] = [rootNode]
        while let current = stack.popLast() {
            nodesByID[current.id] = current
            if let serverSyncRevision {
                current.serverControlSyncRevision = serverSyncRevision
            }
            if current.kind == .element && current.tagName == "NavigationStack" {
                discoveredStacks.append(current)
            }
            if !current.rawChildren.isEmpty {
                for child in current.rawChildren.reversed() {
                    child.parent = current
                    stack.append(child)
                }
            }
        }
        if !discoveredStacks.isEmpty {
            navigationStackNodes.append(contentsOf: discoveredStacks)
        }
        syncNodeCount()
    }

    private func detachAndEvictSubtree(_ node: FyreNode) {
        if let parent = node.parent {
            if parent.rawChildren.last === node {
                parent.children.removeLast()
            } else if let idx = parent.rawChildren.lastIndex(where: { $0 === node }) {
                parent.children.remove(at: idx)
            }
            node.parent = nil
        } else if root === node {
            root = nil
        }

        var removedIDs: [FyreNodeID] = []
        var removedStacks: Set<ObjectIdentifier> = []
        var clearFocus = false
        collectAndRemoveSubtree(
            node,
            removedIDs: &removedIDs,
            removedStacks: &removedStacks,
            clearFocus: &clearFocus
        )

        if !removedStacks.isEmpty {
            navigationStackNodes.removeAll { removedStacks.contains(ObjectIdentifier($0)) }
        }
        if clearFocus {
            focusedNodeID = nil
        }
        if !removedIDs.isEmpty {
            geometry?.removeNodes(removedIDs)
            paintOrderDirty = true
        }
        syncNodeCount()
    }

    private func detachAndEvictBatch(_ nodeIDs: [FyreNodeID]) {
        var targets: [FyreNode] = []
        targets.reserveCapacity(nodeIDs.count)
        var seenTargetIDs: Set<FyreNodeID> = []
        seenTargetIDs.reserveCapacity(nodeIDs.count)
        for id in nodeIDs {
            if let live = nodesByID[id], seenTargetIDs.insert(id).inserted {
                targets.append(live)
            }
        }
        guard !targets.isEmpty else { return }

        // Group parent detachments so each parent removes all targeted children in one O(N) pass.
        var childrenByParent: [ObjectIdentifier: (parent: FyreNode, childPtrs: Set<ObjectIdentifier>)] = [:]
        for target in targets {
            if let parent = target.parent {
                let parentKey = ObjectIdentifier(parent)
                if var bucket = childrenByParent[parentKey] {
                    bucket.childPtrs.insert(ObjectIdentifier(target))
                    childrenByParent[parentKey] = bucket
                } else {
                    childrenByParent[parentKey] = (parent: parent, childPtrs: [ObjectIdentifier(target)])
                }
                target.parent = nil
            } else if root === target {
                root = nil
            }
        }

        for (_, bucket) in childrenByParent {
            // Skip mutating parents that are themselves being evicted in this batch.
            guard !seenTargetIDs.contains(bucket.parent.id) else { continue }
            bucket.parent.children.removeAll { bucket.childPtrs.contains(ObjectIdentifier($0)) }
        }

        var removedIDs: [FyreNodeID] = []
        var removedStacks: Set<ObjectIdentifier> = []
        var clearFocus = false
        for target in targets {
            guard nodesByID[target.id] === target else { continue }
            collectAndRemoveSubtree(
                target,
                removedIDs: &removedIDs,
                removedStacks: &removedStacks,
                clearFocus: &clearFocus
            )
        }

        if !removedStacks.isEmpty {
            navigationStackNodes.removeAll { removedStacks.contains(ObjectIdentifier($0)) }
        }
        if clearFocus {
            focusedNodeID = nil
        }
        if !removedIDs.isEmpty {
            geometry?.removeNodes(removedIDs)
            paintOrderDirty = true
        }
        syncNodeCount()
    }

    private func collectAndRemoveSubtree(
        _ rootNode: FyreNode,
        removedIDs: inout [FyreNodeID],
        removedStacks: inout Set<ObjectIdentifier>,
        clearFocus: inout Bool
    ) {
        let trackedFocus = focusedNodeID
        var stack: [FyreNode] = [rootNode]
        while let current = stack.popLast() {
            guard nodesByID[current.id] === current else { continue }
            nodesByID.removeValue(forKey: current.id)
            removedIDs.append(current.id)
            if trackedFocus == current.id {
                clearFocus = true
            }
            if current.kind == .element && current.tagName == "NavigationStack" {
                removedStacks.insert(ObjectIdentifier(current))
            }
            let detachedChildren = current.drainRawChildrenForEviction()
            if !detachedChildren.isEmpty {
                stack.append(contentsOf: detachedChildren)
            }
        }
    }

    private func syncNodeCount() {
        let currentCount = nodesByID.count
        if nodeCount != currentCount {
            nodeCount = currentCount
        }
    }
}
