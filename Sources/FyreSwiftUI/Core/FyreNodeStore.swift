import Foundation
import Observation
import SwiftUI
import FyreBridge

extension RenderCommit {
    /// The root of the page, if this is a full copy of it. A full copy needs no commit before it.
    var rootID: FyreNodeID? {
        if case .resetDocument(let document) = ops.first { document.root.id } else { nil }
    }

    var isFullCopy: Bool { rootID != nil }
}

/// The elements of the page that a tab shows.
@Observable
@MainActor
public final class FyreNodeStore {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// Result of applying a ``RenderCommit`` batch.
    enum ApplyResult: Sendable, Equatable {
        /// All operations in the commit were validated and applied atomically.
        case applied
        /// A commit with this number, or a newer one, has already been applied. Nothing changes.
        case ignoredDuplicate
        /// The number is zero, or at least one commit before this one is missing. Nothing changes.
        case sequenceGap(expected: UInt64, received: UInt64)
        /// An operation names something that does not exist, or adds a node that is there already. Nothing changes.
        case invalidBatch(reason: String)
    }

    /// The current document root node, if loaded.
    public private(set) var root: FyreNode?

    /// The sequence number of the last successfully applied commit.
    public private(set) var lastSequence: UInt64 = 0

    /// The element that has the focus, if any.
    public private(set) var focusedNodeID: FyreNodeID?

    /// A wish of the page for the focus. It can have the same one twice.
    struct FocusRequest: Equatable {
        let id = UUID()
        let nodeID: FyreNodeID?
        /// Where VoiceOver goes. An element that only holds others cannot have its cursor, but the first thing inside can.
        let voiceOverNodeID: FyreNodeID?
        private let start = ContinuousClock.now

        /// Later, the user has gone on with VoiceOver, and the page does not hear where.
        var isNew: Bool { ContinuousClock.now - start < .seconds(3) }
    }

    /// The last wish of the page, until the user moves the focus. The views follow only this, and not ``focusedNodeID``,
    /// because the user moves the focus in them.
    private(set) var focusRequest: FocusRequest?

    /// The element with a focus that nobody has moved there, and that the page does not know of (client-spec 10.4). An Apple TV gives each
    /// new page one, and a list keeps it when the next page takes over its view.
    @ObservationIgnored
    var firstFocusNodeID: FyreNodeID?

    /// Whether the user or the page has moved the focus since the page began, or since it has removed the element with the focus.
    @ObservationIgnored
    var hasMovedFocus = false

    /// Whether the element that the page wants the focus for has not got it yet. While a dialog closes or a page slides in, an Apple TV moves
    /// no focus.
    @ObservationIgnored
    private(set) var awaitsFocus = false

    /// The lists that have the focus, or that something with the focus is in.
    @ObservationIgnored
    var focusedLists: Set<FyreNodeID> = []

    /// Observable total number of live nodes indexed in this store.
    public private(set) var nodeCount: Int = 0

    /// The `<NavigationStack>`, `<NavigationSplitView>` and `<TabView>` elements in the order of the document, so that
    /// nobody has to look through the whole page for them.
    private(set) var navigationContainers: [FyreNode] = []

    /// Optional geometry snapshot kept in sync on document reset and subtree removal.
    @ObservationIgnored
    weak var geometry: GeometrySnapshot?

    @ObservationIgnored
    private var nodesByID: [FyreNodeID: FyreNode] = [:]

    @ObservationIgnored
    private var paintOrder = FyrePaintOrder()

    @ObservationIgnored
    private var pageDepth = FyrePageDepth()

    /// Whether an element has got more or fewer modifiers since somebody counted how deep the elements are.
    @ObservationIgnored
    private var hasOldDepths = false

    @ObservationIgnored
    private let secrets: FyreSecrets

    /// Whether the user composes a word with an input method (IME) in this text control, or has ended one and the page has not
    /// heard of that yet.
    @ObservationIgnored
    var isComposing: (FyreNodeID) -> Bool = { _ in false }

    /// The root of a covered page with this ID, if the client still has it.
    @ObservationIgnored
    var coveredRoot: (FyreNodeID) -> FyreNode? = { _ in nil }

    /// Whether the app has a view for elements with this tag.
    @ObservationIgnored
    var hasView: (String) -> Bool = { _ in true }

    /// New values that wait until that word is finished.
    @ObservationIgnored
    private(set) var waitingValues: [FyreNodeID: (state: FyreControlState, revision: UInt64)] = [:]

    /// `secrets` say which attributes of the elements hold a password.
    init(geometry: GeometrySnapshot? = nil, secrets: FyreSecrets = FyreSecrets()) {
        self.geometry = geometry
        self.secrets = secrets
    }

    /// Looks up a live ``FyreNode`` in O(1) time by its engine-assigned identifier.
    public func node(for id: FyreNodeID) -> FyreNode? {
        nodesByID[id]
    }

    /// Computes the next expected non-zero commit sequence (wrapping `UInt64.max -> 1`).
    static func nextSequence(after seq: UInt64) -> UInt64 {
        seq == UInt64.max ? 1 : seq &+ 1
    }

    /// Whether `sequence` comes after the last applied number.
    static func isNewer(_ sequence: UInt64, than last: UInt64) -> Bool {
        sequence > last || (sequence == 1 && last == UInt64.max)
    }

    /// Applies all operations in `commit` atomically on the main actor.
    ///
    /// - Rejects reserved `sequence == 0` with `.sequenceGap` and zero mutation.
    /// - Ignores a number that has already been applied, with `.ignoredDuplicate`.
    /// - Takes a full copy of the page with any newer number. Every other commit needs the next one,
    ///   `nextSequence(after: lastSequence)`.
    /// - Checks every operation before it applies the first one. If one of them is not possible, the result is
    ///   `.invalidBatch`, and nothing changes.
    @discardableResult
    func apply(_ commit: RenderCommit) -> ApplyResult {
        apply(commit) { $0() }
    }

    /// The same, but `animated` makes the changes, for example in an animation.
    func apply(_ commit: RenderCommit, animated: (() -> Void) -> Void) -> ApplyResult {
        let signpost = FyreSignposts.beginInterval("ApplyCommit")
        defer { FyreSignposts.endInterval("ApplyCommit", signpost) }

        let expectedSequence = Self.nextSequence(after: lastSequence)
        guard commit.sequence != 0 else {
            return .sequenceGap(expected: expectedSequence, received: 0)
        }
        guard Self.isNewer(commit.sequence, than: lastSequence) else {
            return .ignoredDuplicate
        }
        guard commit.isFullCopy || commit.sequence == expectedSequence else {
            return .sequenceGap(expected: expectedSequence, received: commit.sequence)
        }

        if let problem = CommitCheck.problem(with: commit, on: nodesByID) {
            return .invalidBatch(reason: problem)
        }

        makeRoomForEffects(of: commit)
        animated { applyOps(of: commit) }
        return .applied
    }

    private func applyOps(of commit: RenderCommit) {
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

        if hasOldDepths, pageDepth.canBeTooDeep { updateDepths() }
        decideClientStack()

        lastSequence = commit.sequence
    }

    /// Decides for each `<NavigationStack>` that is new on the screen whether it stands for the client's stack.
    ///
    /// What a script puts next to it later, or takes away there, changes nothing. In another native stack, SwiftUI would build
    /// all of its views again, and whoever is typing would lose the keyboard.
    private func decideClientStack() {
        let newStacks = navigationContainers.filter {
            $0.tagName == "NavigationStack" && $0.isClientStack == nil && !$0.isInHiddenElement
        }
        guard !newStacks.isEmpty else { return }
        let outermostStack = root?.outermostStack(hasView: hasView)
        for stack in newStacks { stack.isClientStack = stack === outermostStack }
    }

    /// Leaves the nodes to the page that another one covers now, and goes on with a copy of them.
    func leaveNodes() -> FyreNode? {
        guard let original = root else { return nil }
        geometry?.removeNodes(Array(nodesByID.keys))
        nodesByID.removeAll(keepingCapacity: true)
        navigationContainers.removeAll(keepingCapacity: true)
        let copy = original.copy()
        registerSubtree(copy, serverSyncRevision: nil)
        root = copy
        return original
    }

    /// Clears all nodes, focus state, sequence tracking, and associated geometry.
    func reset() {
        root?.unlinkSubtreeIteratively()
        nodesByID.removeAll(keepingCapacity: false)
        waitingValues.removeAll()
        if !navigationContainers.isEmpty {
            navigationContainers.removeAll(keepingCapacity: false)
        }
        paintOrder = FyrePaintOrder()
        syncNodeCount()
        geometry?.reset()
        if root != nil {
            root = nil
        }
        noteFocus(nil)
        if lastSequence != 0 {
            lastSequence = 0
        }
    }

    /// Gives the elements that have come onto the screen their places in the paint order, and takes them from those that
    /// have left it. Returns the elements whose number has changed.
    func placeInPaintOrder(_ shown: [FyreNode], hidden: Set<FyreNodeID>) -> [FyreNode] {
        paintOrder.place(shown, hidden: hidden) { nodesByID[$0] }
    }

    /// Reclaims excess hash-table buffer capacity after large tree shrinks or memory pressure.
    func shrinkIfNeeded() {
        guard nodesByID.capacity > max(64, nodesByID.count * 4) else { return }
        var compacted: [FyreNodeID: FyreNode] = [:]
        compacted.reserveCapacity(nodesByID.count)
        for (id, node) in nodesByID {
            compacted[id] = node
        }
        nodesByID = compacted
    }

    // MARK: - Individual Operation Application

    private func applyOp(_ op: RenderOp, styleTable: [String]) {
        switch op {
        case .resetDocument(let document):
            let previous = nodesByID
            let isNewPage = document.root.id != root?.id
            nodesByID.removeAll(keepingCapacity: true)
            if !navigationContainers.isEmpty {
                navigationContainers.removeAll(keepingCapacity: true)
            }

            // Another page has nodes of its own. The user may come back to those that are there now. If the user has just
            // come back to a page that the engine has kept, its nodes are the ones from before.
            let known = isNewPage ? coveredRoot(document.root.id)?.nodesOfPage ?? [:] : previous
            let newRoot = makeTree(from: document.root, keeping: known, isReturning: isNewPage)
            pageDepth = FyrePageDepth()
            hasOldDepths = false
            let resetSyncRev = FyreNode.allocateServerControlSyncRevision()
            registerSubtree(newRoot, serverSyncRevision: resetSyncRev)
            if root !== newRoot {
                root = newRoot
            }

            let removed = previous.values.filter { nodesByID[$0.id] !== $0 }
            if !isNewPage {
                for node in removed {
                    _ = node.drainRawChildrenForEviction()
                }
            }
            geometry?.removeNodes(removed.map(\.id))
            if isNewPage {
                forgetFocus()
                focusedLists = []
                // On a page that comes back, the same element has the focus.
                if let focusedNode = nodesByID.values.first(where: { $0.interactionStates.contains(.focus) }) {
                    setFocus(focusedNode.id)
                    // If the element is new and the engine knows no selection, nobody does.
                    focusedNode.isWaitingForFocus = !known.isEmpty || focusedNode.selectedPositions != nil
                }
            } else if let focusedNodeID, nodesByID[focusedNodeID] == nil {
                forgetFocus()
            }
            if isNewPage {
                paintOrder = FyrePaintOrder()
            } else {
                paintOrder.isStale = true
            }
            shrinkIfNeeded()

        case .insertSubtree(let parentID, let previousSiblingID, let subtree):
            guard let parent = nodesByID[parentID] else { return }

            let hadContainers = !navigationContainers.isEmpty
            let previousCount = navigationContainers.count
            let newNode = FyreNode(subtree: subtree, parent: parent, secrets: secrets)
            registerSubtree(newNode, serverSyncRevision: nil)

            parent.insertChild(newNode, after: previousSiblingID)
            newNode.parent = parent

            if hadContainers && navigationContainers.count > previousCount {
                var order = FyreDocumentOrder()
                navigationContainers.sort { order.isBefore($0, $1) }
            }

        case .removeNode(let nodeID):
            if let node = nodesByID[nodeID] {
                detachAndEvictSubtree(node)
            }

        case .setAttribute(let nodeID, let name, let value):
            _ = nodesByID[nodeID]?.setAttribute(name, value: value)

        case .removeAttribute(let nodeID, let name):
            _ = nodesByID[nodeID]?.removeAttribute(name)

        case .setText(let nodeID, let value):
            if let node = nodesByID[nodeID], node.textValue != value {
                node.textValue = value
            }

        case .setControlState(let nodeID, let state, let acknowledgedEditRevision):
            if let node = nodesByID[nodeID] {
                setControlState(state, acknowledging: acknowledgedEditRevision, for: node)
            }

        case .setFocus(let nodeID):
            setFocus(nodeID)

        case .setInteractionStates(let nodeID, let states):
            if let node = nodesByID[nodeID], node.interactionStates != states {
                node.interactionStates = states
            }

        case .scrollTo, .scrollIntoView:
            // Handled imperatively by FyreTabSession after all structural commit ops apply.
            break

        case .setResolvedStyles(let nodeID, let statements):
            if let node = nodesByID[nodeID] {
                setStyle(statements, of: node)
            }

        case .setInternedStyles(let nodeID, let indices):
            if let node = nodesByID[nodeID] {
                setStyle(indices.map { styleTable[$0] }, of: node)
            }

        case .setPreparedModifiers(let nodeID, let modifiers):
            if let node = nodesByID[nodeID], node.preparedModifiers != modifiers {
                node.preparedModifiers = modifiers
                hasOldDepths = true
                pageDepth.add(node)
            }
        }
    }

    /// Changes which elements have room for a scale and a rotation, before `commit` changes anything else.
    ///
    /// SwiftUI builds their views again for that. Nobody sees it, because everything still has its old value, and nothing is
    /// animated. Then `commit` can scale the elements in its own animation.
    private func makeRoomForEffects(of commit: RenderCommit) {
        guard !commit.isFullCopy else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            for op in commit.ops {
                switch op {
                case .setPreparedModifiers(let nodeID, _):
                    if let node = nodesByID[nodeID], node.hasEffect { keepRoomForEffect(of: node) }
                    applyOp(op, styleTable: [])
                case .setAttribute(let nodeID, "style", let style):
                    // Without a style sheet, the client reads the style itself.
                    guard let node = nodesByID[nodeID], node.resolvedStyleStatements == nil else { continue }
                    if node.hasEffect || StyleEffect.isIn(style) || style.isEndlessAnimation { keepRoomForEffect(of: node) }
                case .removeAttribute(let nodeID, "style"):
                    guard let node = nodesByID[nodeID], node.resolvedStyleStatements == nil else { continue }
                    if node.hasEffect { keepRoomForEffect(of: node) }
                default:
                    break
                }
            }
            // SwiftUI must not draw elements that have become too deep.
            if hasOldDepths, pageDepth.canBeTooDeep { updateDepths() }
        }
    }

    /// For the way back, and for the next time.
    private func keepRoomForEffect(of node: FyreNode) {
        // On a page that is nearly too deep, the room could cost an element its place.
        guard !node.keepsRoomForEffect, !pageDepth.canBeTooDeep else { return }
        node.keepsRoomForEffect = true
        hasOldDepths = true
        pageDepth.add(node)
    }

    // MARK: - Focus

    /// The page moves the focus.
    private func setFocus(_ nodeID: FyreNodeID?) {
        let previous = (focusedNodeID ?? firstFocusNodeID).flatMap { nodesByID[$0] }, next = nodeID.flatMap { nodesByID[$0] }
        let isWaiting = next !== previous || awaitsFocus
        noteFocus(nodeID)
        awaitsFocus = next != nil && isWaiting
        let goal = next?.firstForVoiceOver
        let request = FocusRequest(nodeID: nodeID, voiceOverNodeID: goal?.id)
        focusRequest = request
        // Only the views of these two have to update.
        for node in [previous, next] { node?.focusRequest = request }
        // A screen reader goes there, too. For that, SwiftUI builds the view of the element again, and one with the focus would lose it.
        if FyreScreenReader.isOn, let goal, goal !== previous, !goal.hasHadFocus { goal.hasHadFocus = true }
    }

    /// The element that the page wants the focus for asks for it once more, and that is the last time.
    func repeatFocusRequest() {
        awaitsFocus = false
        guard let last = focusRequest, let node = last.nodeID.flatMap({ nodesByID[$0] }) else { return }
        let request = FocusRequest(nodeID: last.nodeID, voiceOverNodeID: last.voiceOverNodeID)
        focusRequest = request
        node.focusRequest = request
    }

    /// The view of an element has the focus now.
    func focusArrived(at nodeID: FyreNodeID) {
        if nodeID == focusedNodeID { awaitsFocus = false }
    }

    /// The page is new, or has removed the element that had the focus. Then nothing has it, as in a browser, also if the system of an Apple TV
    /// chooses another element.
    private func forgetFocus() {
        noteFocus(nil)
        hasMovedFocus = false
    }

    /// A text control has a new view, and gets the focus and the cursor back that it had.
    func returnFocus(to nodeID: FyreNodeID) {
        guard let node = nodesByID[nodeID] else { return }
        setFocus(nodeID)
        node.isWaitingForFocus = true
    }

    /// The focus has moved, and not because the page wants it. So what the page has wanted before does not count any more.
    func noteFocus(_ nodeID: FyreNodeID?) {
        firstFocusNodeID = nil
        hasMovedFocus = true
        awaitsFocus = false
        if focusRequest != nil { focusRequest = nil }
        guard focusedNodeID != nodeID else { return }
        if nodeID != nil { focusedNodeID.flatMap { nodesByID[$0] }?.isWaitingForFocus = false }
        focusedNodeID = nodeID
    }

    // MARK: - Styles

    private func setStyle(_ statements: [String]?, of node: FyreNode) {
        guard node.resolvedStyleStatements != statements else { return }
        let previousNumber = node.numberOfModifiers
        node.resolvedStyleStatements = statements
        // SwiftUI builds the view again now, so it does not have to when a scale comes.
        if node.hasEndlessAnimation { keepRoomForEffect(of: node) }
        guard node.numberOfModifiers != previousNumber else { return }
        hasOldDepths = true
        if node.numberOfModifiers > previousNumber { pageDepth.add(node) }
    }

    /// Counts again how deep each element is.
    private func updateDepths() {
        hasOldDepths = false
        var stack = [root].compactMap(\.self)
        while let node = stack.popLast() {
            node.updateDepth(onlyStyles: true)
            stack += node.rawChildren
        }
    }

    // MARK: - Full Copies of the Page

    /// Builds the tree of a full copy. An element that the page still has keeps its node,
    /// and with it its view, its focus and the numbers of its edits.
    ///
    /// `isReturning` says that nobody could use the page until now.
    private func makeTree(
        from copy: FyreSubtreeNode, keeping previous: [FyreNodeID: FyreNode], isReturning: Bool
    ) -> FyreNode {
        func makeNode(_ copy: FyreSubtreeNode, parent: FyreNode?) -> FyreNode {
            guard let node = previous[copy.id], node.kind == copy.kind, node.tagName == copy.tagName else {
                return FyreNode(withoutChildren: copy, parent: parent, secrets: secrets)
            }
            node.move(to: parent)
            // The engine has seen every edit by now, or will never see it.
            if isReturning { node.acknowledgedEditRevision = node.outboundEditRevision }
            update(node, from: copy)
            node.updateDepth()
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
            node.toldValues = node.toldValues.filter { node.attributes[$0.key] == copy.attributes[$0.key] }
            node.attributes = copy.attributes
        }
        if node.interactionStates != copy.interactionStates {
            node.interactionStates = copy.interactionStates
        }
        if node.resolvedStyleStatements != copy.resolvedStyleStatements {
            node.resolvedStyleStatements = copy.resolvedStyleStatements
        }
        if node.preparedModifiers != copy.preparedModifiers {
            node.preparedModifiers = copy.preparedModifiers
        }
        // Until the engine has answered the newest edit, the value in the copy can be older than that. The engine does not know either that
        // the user has stayed in the same tab on the way to this page.
        if node.acknowledgedEditRevision >= node.outboundEditRevision, node.stateOfEngine != copy.controlState {
            var state = copy.controlState
            // The page has not just selected what the copy says. The user can have moved the cursor since.
            if case .text(node.typedText, _, _) = state { state = .text(value: node.typedText) }
            setControlState(state, acknowledging: node.outboundEditRevision, for: node)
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
            // The engine can know more edits, if the client has built the element anew.
            node.outboundEditRevision = revision
            // A full copy brings the last answer once more.
            if state == node.stateOfEngine { return }
        }
        node.stateOfEngine = nil
        var next = Self.sanitizedControlState(state)
        if case .text(let text, let start, let end) = next {
            if case .text(text, _, _) = node.controlState, revision != 0 || (start == nil && end == nil) {
                // The answer to an edit leaves the selection alone if it does not change the text. The user can have
                // moved the cursor since.
                next = node.controlState
            } else {
                node.hasNewSelection = start != nil || end != nil
            }
        }
        if node.controlState != next {
            // A text that the page sets by itself is not one that the user has changed.
            if revision == 0 { node.textHashBeforeEdit = nil }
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

    func showWaitingValues() {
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

    // MARK: - Iterative Subtree Registration & Eviction

    private func registerSubtree(_ rootNode: FyreNode, serverSyncRevision: UInt64?) {
        var discovered: [FyreNode] = []
        var pageDepth = pageDepth
        var stack: [FyreNode] = [rootNode]
        while let current = stack.popLast() {
            nodesByID[current.id] = current
            if current.hasEndlessAnimation { current.keepAnimation(in: rootNode) }
            // Its depth has been counted without that room.
            if current.keepsRoomForEffect { hasOldDepths = true }
            pageDepth.add(current)
            if let serverSyncRevision {
                current.serverControlSyncRevision = serverSyncRevision
            }
            if current.isNavigationContainer {
                discovered.append(current)
            }
            if !current.rawChildren.isEmpty {
                for child in current.rawChildren.reversed() {
                    child.parent = current
                    stack.append(child)
                }
            }
        }
        self.pageDepth = pageDepth
        if !discovered.isEmpty {
            navigationContainers.append(contentsOf: discovered)
        }
        syncNodeCount()
    }

    private func detachAndEvictSubtree(_ node: FyreNode) {
        if let parent = node.parent {
            parent.removeChild(node)
            node.parent = nil
        } else if root === node {
            root = nil
        }

        var removedIDs: [FyreNodeID] = []
        var removedContainers: Set<ObjectIdentifier> = []
        var clearFocus = false
        collectAndRemoveSubtree(
            node,
            removedIDs: &removedIDs,
            removedContainers: &removedContainers,
            clearFocus: &clearFocus
        )

        if !removedContainers.isEmpty {
            navigationContainers.removeAll { removedContainers.contains(ObjectIdentifier($0)) }
        }
        if clearFocus {
            forgetFocus()
        }
        if !removedIDs.isEmpty {
            geometry?.removeNodes(removedIDs)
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
        var removedContainers: Set<ObjectIdentifier> = []
        var clearFocus = false
        for target in targets {
            guard nodesByID[target.id] === target else { continue }
            collectAndRemoveSubtree(
                target,
                removedIDs: &removedIDs,
                removedContainers: &removedContainers,
                clearFocus: &clearFocus
            )
        }

        if !removedContainers.isEmpty {
            navigationContainers.removeAll { removedContainers.contains(ObjectIdentifier($0)) }
        }
        if clearFocus {
            forgetFocus()
        }
        if !removedIDs.isEmpty {
            geometry?.removeNodes(removedIDs)
        }
        syncNodeCount()
    }

    private func collectAndRemoveSubtree(
        _ rootNode: FyreNode,
        removedIDs: inout [FyreNodeID],
        removedContainers: inout Set<ObjectIdentifier>,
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
            if current.isNavigationContainer {
                removedContainers.insert(ObjectIdentifier(current))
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
