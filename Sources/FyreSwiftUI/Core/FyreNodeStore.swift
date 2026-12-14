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

            root?.unlinkSubtreeIteratively()
            nodesByID.removeAll(keepingCapacity: true)
            if !navigationStackNodes.isEmpty {
                navigationStackNodes.removeAll(keepingCapacity: true)
            }
            geometry?.reset()
            if focusedNodeID != nil {
                focusedNodeID = nil
            }

            let newRoot = FyreNode(subtree: rootSubtree)
            let resetSyncRev = FyreNode.allocateServerControlSyncRevision()
            registerSubtree(newRoot, serverSyncRevision: resetSyncRev)
            root = newRoot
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
            syncControlStateIfNeeded(
                for: node,
                mutatedAttribute: name,
                isRemoval: false,
                isServerAuthoritative: true
            )

        case .removeAttribute(let nodeID, let name):
            guard let node = nodesByID[nodeID] else {
                Self.logger.debug("removeAttribute ignored: missing node \(nodeID)")
                return
            }
            let removed = node.removeAttribute(name)
            if removed || Self.isControlStateAttribute(name, for: node.controlState) {
                syncControlStateIfNeeded(
                    for: node,
                    mutatedAttribute: name,
                    isRemoval: true,
                    isServerAuthoritative: true
                )
            }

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
            let sanitized = Self.sanitizedControlState(state)
            if acknowledgedEditRevision == 0 {
                // Authoritative server override: always apply and synchronize revision watermark.
                node.acknowledgedEditRevision = node.outboundEditRevision
                if node.controlState != sanitized {
                    node.controlState = sanitized
                }
                node.bumpServerControlSyncRevision()
            } else if acknowledgedEditRevision < node.outboundEditRevision {
                // Stale echo of an earlier local edit: ignore to preserve in-flight text/UTF-16 cursor.
                return
            } else {
                node.acknowledgedEditRevision = acknowledgedEditRevision
                // Preserve local selection bounds if text matches and server omitted explicit bounds.
                let reconciled: FyreControlState
                if case let .text(newValue, nil, nil) = sanitized,
                   case let .text(curValue, curStart, curEnd) = node.controlState,
                   newValue == curValue
                {
                    reconciled = .text(value: newValue, selectionStart: curStart, selectionEnd: curEnd)
                } else {
                    reconciled = sanitized
                }
                if node.controlState != reconciled {
                    node.controlState = reconciled
                }
                node.bumpServerControlSyncRevision()
            }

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

    // MARK: - Control-Attribute Synchronization

    private static func isControlStateAttribute(_ name: String, for state: FyreControlState) -> Bool {
        switch state {
        case .none:
            return false
        case .text:
            return name == "value" || name == "text"
        case .checked:
            return name == "isOn" || name == "checked" || name == "isExpanded"
        case .numeric:
            return name == "value" || name == "min" || name == "lowerBound"
                || name == "max" || name == "upperBound" || name == "step"
        case .selection:
            return name == "selection" || name == "value" || name == "values"
        case .date:
            return name == "selection" || name == "value" || name == "date"
        case .multiDate:
            return name == "selection" || name == "value" || name == "values" || name == "dates"
        case .color:
            return name == "selection" || name == "value" || name == "color"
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

    private func syncControlStateIfNeeded(
        for node: FyreNode,
        mutatedAttribute name: String,
        isRemoval: Bool,
        isServerAuthoritative: Bool
    ) {
        switch node.controlState {
        case .none:
            return

        case .text(_, let selectionStart, let selectionEnd):
            guard name == "value" || name == "text" else { return }
            let nextText: String
            if !isRemoval, let direct = node.attributeValue(for: name) {
                nextText = direct
            } else {
                nextText = node.attributeValue(for: "value") ?? node.attributeValue(for: "text") ?? ""
            }
            let bounds = Self.sanitizedSelectionBounds(
                start: selectionStart,
                end: selectionEnd,
                textLength: nextText.utf16.count
            )
            let updated: FyreControlState = .text(
                value: nextText,
                selectionStart: bounds.start,
                selectionEnd: bounds.end
            )
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }

        case .checked:
            guard name == "isOn" || name == "checked" || name == "isExpanded" else { return }
            let nextChecked: Bool
            if !isRemoval, let raw = node.attributeValue(for: name) {
                nextChecked = raw != "false"
            } else {
                nextChecked = node.boolAttribute("isOn")
                    || node.boolAttribute("checked")
                    || node.boolAttribute("isExpanded")
            }
            let updated: FyreControlState = .checked(nextChecked)
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }

        case .numeric(let curValue, let curMin, let curMax, let curStep):
            switch name {
            case "value":
                let nextValue: Double
                if isRemoval {
                    nextValue = curMin ?? 0
                } else if let parsed = Self.parseFiniteDouble(node.attributeValue(for: "value")) {
                    nextValue = parsed
                } else {
                    return
                }
                let updated: FyreControlState = .numeric(
                    value: nextValue,
                    min: curMin,
                    max: curMax,
                    step: curStep
                )
                if node.controlState != updated {
                    node.controlState = updated
                }
                if isServerAuthoritative {
                    node.bumpServerControlSyncRevision()
                }

            case "min", "lowerBound":
                let raw = (!isRemoval ? node.attributeValue(for: name) : nil)
                    ?? node.attributeValue(for: "lowerBound")
                    ?? node.attributeValue(for: "min")
                let parsedMin = Self.parseFiniteDouble(raw)
                let bounds = Self.sanitizedNumericBounds(min: parsedMin, max: curMax)
                let updated: FyreControlState = .numeric(
                    value: curValue,
                    min: bounds.min,
                    max: bounds.max,
                    step: curStep
                )
                if node.controlState != updated {
                    node.controlState = updated
                }
                if isServerAuthoritative {
                    node.bumpServerControlSyncRevision()
                }

            case "max", "upperBound":
                let raw = (!isRemoval ? node.attributeValue(for: name) : nil)
                    ?? node.attributeValue(for: "upperBound")
                    ?? node.attributeValue(for: "max")
                let parsedMax = Self.parseFiniteDouble(raw)
                let bounds = Self.sanitizedNumericBounds(min: curMin, max: parsedMax)
                let updated: FyreControlState = .numeric(
                    value: curValue,
                    min: bounds.min,
                    max: bounds.max,
                    step: curStep
                )
                if node.controlState != updated {
                    node.controlState = updated
                }
                if isServerAuthoritative {
                    node.bumpServerControlSyncRevision()
                }

            case "step":
                let parsedStep = Self.parseFiniteDouble(node.attributeValue(for: "step"))
                let nextStep = parsedStep.flatMap { $0 > 0 ? $0 : nil }
                let updated: FyreControlState = .numeric(
                    value: curValue,
                    min: curMin,
                    max: curMax,
                    step: nextStep
                )
                if node.controlState != updated {
                    node.controlState = updated
                }
                if isServerAuthoritative {
                    node.bumpServerControlSyncRevision()
                }

            default:
                return
            }

        case .selection:
            guard name == "selection" || name == "value" || name == "values" else { return }
            let nextValues: [String]
            if name == "values", let rawValues = node.attributeValue(for: "values") {
                nextValues = Self.parseCommaSeparatedList(rawValues)
            } else if !isRemoval, let raw = node.attributeValue(for: name) {
                if raw.isEmpty {
                    nextValues = []
                } else if node.boolAttribute("multiple") {
                    nextValues = Self.parseCommaSeparatedList(raw)
                } else {
                    nextValues = [raw]
                }
            } else if let rawValues = node.attributeValue(for: "values") {
                nextValues = Self.parseCommaSeparatedList(rawValues)
            } else if let single = node.attributeValue(for: "selection") ?? node.attributeValue(for: "value"),
                      !single.isEmpty
            {
                nextValues = node.boolAttribute("multiple") ? Self.parseCommaSeparatedList(single) : [single]
            } else {
                nextValues = []
            }
            let updated: FyreControlState = .selection(values: nextValues)
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }

        case .date:
            guard name == "selection" || name == "value" || name == "date" else { return }
            let nextISO = (!isRemoval ? node.attributeValue(for: name) : nil)
                ?? node.attributeValue(for: "selection")
                ?? node.attributeValue(for: "value")
                ?? node.attributeValue(for: "date")
                ?? ""
            let updated: FyreControlState = .date(iso8601: nextISO)
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }

        case .multiDate:
            guard name == "selection" || name == "value" || name == "values" || name == "dates" else { return }
            let raw = (!isRemoval ? node.attributeValue(for: name) : nil)
                ?? node.attributeValue(for: "selection")
                ?? node.attributeValue(for: "values")
                ?? node.attributeValue(for: "value")
                ?? node.attributeValue(for: "dates")
                ?? ""
            let nextValues = Self.parseStringList(raw)
            let updated: FyreControlState = .multiDate(iso8601Values: nextValues)
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }

        case .color:
            guard name == "selection" || name == "value" || name == "color" else { return }
            let nextCSS = (!isRemoval ? node.attributeValue(for: name) : nil)
                ?? node.attributeValue(for: "selection")
                ?? node.attributeValue(for: "value")
                ?? node.attributeValue(for: "color")
                ?? ""
            let updated: FyreControlState = .color(cssValue: nextCSS)
            if node.controlState != updated {
                node.controlState = updated
            }
            if isServerAuthoritative {
                node.bumpServerControlSyncRevision()
            }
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

    private static func parseCommaSeparatedList(_ raw: String) -> [String] {
        guard !raw.isEmpty else { return [] }
        return raw
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func parseStringList(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data)
        {
            return decoded
        }
        return parseCommaSeparatedList(trimmed)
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
