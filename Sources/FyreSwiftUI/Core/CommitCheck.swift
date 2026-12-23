import FyreBridge

/// Follows the operations of a commit without changing the page, to find out whether all of them can be applied.
@MainActor
struct CommitCheck {
    /// A commit can take a node away and add one with the same ID. So a node that the commit adds is found by its
    /// place in ``added``.
    private enum Place: Equatable {
        case page(FyreNodeID)
        case added(Int)
    }

    private struct AddedNode {
        let parent: Place?
        let canHaveChildren: Bool
        var isRemoved = false
    }

    private var page: [FyreNodeID: FyreNode]
    private let styleCount: Int
    private var removed: Set<FyreNodeID> = []
    private var added: [AddedNode] = []
    private var indexInAdded: [FyreNodeID: Int] = [:]
    private var hasRemovedNodes = false
    private var lastInsertion: (parentID: FyreNodeID, parent: Place, nodeID: FyreNodeID)?

    private init(page: [FyreNodeID: FyreNode], styleCount: Int) {
        self.page = page
        self.styleCount = styleCount
    }

    /// Says why `commit` cannot be applied to `page`, or returns `nil` if it can.
    static func problem(with commit: RenderCommit, on page: [FyreNodeID: FyreNode]) -> String? {
        var check = CommitCheck(page: page, styleCount: commit.styleTable.count)
        for op in commit.ops {
            if let problem = check.problem(with: op) { return problem }
        }
        return nil
    }

    private mutating func problem(with op: RenderOp) -> String? {
        switch op {
        case .resetDocument(let document):
            self = CommitCheck(page: [:], styleCount: styleCount)
            return add(document.root, to: nil)

        case .insertSubtree(let parentID, let previousSiblingID, let node):
            // A long list comes as one insertion after the other.
            if let last = lastInsertion, last.parentID == parentID, last.nodeID == previousSiblingID {
                lastInsertion?.nodeID = node.id
                return add(node, to: last.parent)
            }
            guard let parent = place(of: parentID) else { return "there is no node \(parentID)" }
            guard canHaveChildren(parent) else { return "node \(parentID) cannot have children" }
            if let previousSiblingID, self.parent(of: previousSiblingID) != parent {
                return "node \(previousSiblingID) is not a child of node \(parentID)"
            }
            lastInsertion = (parentID, parent, node.id)
            return add(node, to: parent)

        case .removeNode(let nodeID):
            return remove(nodeID)

        case .setInternedStyles(let nodeID, let indices):
            if let index = indices.first(where: { !(0..<styleCount).contains($0) }) {
                return "the style table has no entry \(index)"
            }
            return problem(withTarget: nodeID)

        case .setFocus(nil):
            return nil

        case .setAttribute(let nodeID, _, _), .removeAttribute(let nodeID, _), .setText(let nodeID, _),
             .setControlState(let nodeID, _, _), .setFocus(let nodeID?), .setInteractionStates(let nodeID, _),
             .scrollTo(let nodeID, _, _, _), .scrollIntoView(let nodeID, _, _), .setResolvedStyles(let nodeID, _),
             .setPreparedModifiers(let nodeID, _):
            return problem(withTarget: nodeID)
        }
    }

    private func problem(withTarget nodeID: FyreNodeID) -> String? {
        place(of: nodeID) == nil ? "there is no node \(nodeID)" : nil
    }

    // MARK: - Nodes

    private func place(of nodeID: FyreNodeID) -> Place? {
        if page[nodeID] != nil, !removed.contains(nodeID) {
            return .page(nodeID)
        }
        return indexInAdded[nodeID].map(Place.added).flatMap { exists($0) ? $0 : nil }
    }

    /// Whether neither the node nor one around it has been removed.
    private func exists(_ place: Place) -> Bool {
        guard hasRemovedNodes else { return true }
        var place = place
        while case .added(let index) = place {
            guard !added[index].isRemoved else { return false }
            guard let parent = added[index].parent else { return true }
            place = parent
        }
        guard case .page(let nodeID) = place else { return true }
        return !removed.contains(nodeID)
    }

    private func parent(of nodeID: FyreNodeID) -> Place? {
        switch place(of: nodeID) {
        case .page: page[nodeID]?.parent.map { .page($0.id) }
        case .added(let index): added[index].parent
        case nil: nil
        }
    }

    private func canHaveChildren(_ place: Place) -> Bool {
        switch place {
        case .page(let nodeID): page[nodeID]?.kind.canHaveChildren == true
        case .added(let index): added[index].canHaveChildren
        }
    }

    private mutating func add(_ root: FyreSubtreeNode, to parent: Place?) -> String? {
        guard let place = addWithoutChildren(root, to: parent) else { return "there already is a node \(root.id)" }
        var stack = root.children.isEmpty ? [] : [(children: root.children, parent: place)]
        while let (children, parent) = stack.popLast() {
            for node in children {
                guard let place = addWithoutChildren(node, to: parent) else { return "there already is a node \(node.id)" }
                if !node.children.isEmpty {
                    stack.append((node.children, place))
                }
            }
        }
        return nil
    }

    /// Returns `nil` if there already is a node with this ID.
    private mutating func addWithoutChildren(_ node: FyreSubtreeNode, to parent: Place?) -> Place? {
        if page[node.id] != nil, !removed.contains(node.id) { return nil }
        let place = Place.added(added.count)
        if let previous = indexInAdded.updateValue(added.count, forKey: node.id), exists(.added(previous)) { return nil }
        added.append(AddedNode(parent: parent, canHaveChildren: node.kind.canHaveChildren))
        return place
    }

    private mutating func remove(_ nodeID: FyreNodeID) -> String? {
        guard let place = place(of: nodeID) else { return "there is no node \(nodeID)" }
        hasRemovedNodes = true
        lastInsertion = nil
        switch place {
        case .added(let index):
            added[index].isRemoved = true
        case .page:
            removed.insert(nodeID)
            var level = page[nodeID]?.rawChildren ?? []
            while !level.isEmpty {
                var nextLevel: [FyreNode] = []
                for node in level where removed.insert(node.id).inserted {
                    nextLevel += node.rawChildren
                }
                level = nextLevel
            }
        }
        return nil
    }
}

private extension FyreNodeKind {
    var canHaveChildren: Bool {
        switch self {
        case .document, .element, .documentFragment, .template: true
        case .text, .comment, .documentType: false
        }
    }
}
