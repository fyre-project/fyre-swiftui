import FyreBridge

/// A screen from the `<head>` of a page as it is kept in a file: with its finished styles, but without its secrets.
struct SavedTemplate: Codable, Sendable {
    /// An element or a text. What it does not have takes no space in the file.
    private struct Node: Codable {
        let kind: UInt8
        let tagName: String?
        let text: String?
        let attributes: [String: String]?
        let controlState: FyreControlState?
        let interactionStates: UInt32?
        let styles: [String]?
        let preparedModifiers: UInt8?
        let childCount: Int?
    }

    let presentation: FyreLifecyclePresentation
    /// In the order of the page, so the children of a node come right after it.
    private let nodes: [Node]

    init(_ template: FyreLifecycleTemplate, hiding secrets: FyreSecrets) {
        presentation = template.presentation
        var nodes: [Node] = []
        var stack = [template.subtree]
        while let node = stack.popLast() {
            let state = secrets.hide(in: node.controlState, of: node.tagName, attributes: node.attributes)
            nodes.append(Node(
                kind: node.kind.rawValue,
                tagName: node.tagName.nonEmpty,
                text: node.textValue.nonEmpty,
                attributes: secrets.hide(in: node.attributes, of: node.tagName).nonEmpty,
                controlState: state == .none ? nil : state,
                interactionStates: node.interactionStates.isEmpty ? nil : node.interactionStates.rawValue,
                styles: node.resolvedStyleStatements,
                preparedModifiers: node.preparedModifiers.isEmpty ? nil : node.preparedModifiers.rawValue,
                childCount: node.children.nonEmpty?.count
            ))
            stack += node.children.reversed()
        }
        self.nodes = nodes
    }

    /// Builds the screen again. Returns `nil` if the file is damaged.
    func makeSubtree() -> FyreSubtreeNode? {
        // From the end, so the children of a node are there before the node itself.
        var finished: [FyreSubtreeNode] = []
        for (index, node) in nodes.enumerated().reversed() {
            let childCount = node.childCount ?? 0
            guard let kind = FyreNodeKind(rawValue: node.kind), (0...finished.count).contains(childCount) else { return nil }
            let children = Array(finished.suffix(childCount).reversed())
            finished.removeLast(childCount)
            finished.append(FyreSubtreeNode(
                id: FyreNodeID(index + 1),
                kind: kind,
                tagName: node.tagName ?? "",
                textValue: node.text ?? "",
                attributes: node.attributes ?? [:],
                controlState: node.controlState ?? .none,
                interactionStates: FyreInteractionStates(rawValue: node.interactionStates ?? 0),
                resolvedStyleStatements: node.styles,
                preparedModifiers: FyrePreparedModifiers(rawValue: node.preparedModifiers ?? 0),
                children: children
            ))
        }
        return finished.count == 1 ? finished[0] : nil
    }
}

private extension Collection {
    var nonEmpty: Self? { isEmpty ? nil : self }
}
