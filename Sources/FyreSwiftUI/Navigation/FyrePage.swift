import Foundation
import FyreBridge

/// A page that another one covers. It keeps its nodes, and so SwiftUI keeps its views, until the user comes back.
@MainActor
struct FyreCoveredPage {
    let entryKey: String
    let entryIndex: Int
    let url: URL?
    /// The page gets them back when the user returns.
    var files: FyrePageFiles
    let root: FyreNode
    /// In the order of the document.
    let navigationStacks: [FyreNode]

    /// Nobody can type in a covered page, so it forgets its passwords. The engine still has them.
    init(
        entryKey: String, entryIndex: Int = 0, url: URL? = nil, files: FyrePageFiles = FyrePageFiles(), root: FyreNode
    ) {
        self.entryKey = entryKey
        self.entryIndex = entryIndex
        self.url = url
        self.files = files
        self.root = root
        var navigationStacks: [FyreNode] = []
        var stack = [root]
        while let node = stack.popLast() {
            node.hideSecrets()
            if node.kind == .element, node.tagName == "NavigationStack" { navigationStacks.append(node) }
            stack.append(contentsOf: node.rawChildren.reversed())
        }
        self.navigationStacks = navigationStacks
    }
}

/// What the views of a history entry show.
@MainActor
struct FyreShownPage {
    /// `nil` if the page has to come from the engine first.
    let root: FyreNode?
    /// Without those that are hidden.
    let navigationStacks: [FyreNode]
    /// Whether nobody can use the page, because another one covers it or because the engine is not there yet.
    let isFrozen: Bool
}

extension FyreTabSession {
    func page(for entry: NavigationCoordinator.StackEntry?) -> FyreShownPage {
        func shown(_ root: FyreNode?, _ stacks: [FyreNode], isFrozen: Bool) -> FyreShownPage {
            FyreShownPage(root: root, navigationStacks: stacks.filter { !$0.isInHiddenElement }, isFrozen: isFrozen)
        }
        if let page = entry.flatMap({ navigation.coveredPage(for: $0.id) }) {
            return shown(page.root, page.navigationStacks, isFrozen: true)
        }
        let isFrozen = entry != navigation.topEntry
        let committedKey = navigation.activeCommittedEntryKey
        guard entry == nil || committedKey == nil || committedKey == entry?.id else {
            return shown(nil, [], isFrozen: true)
        }
        return shown(store.root, store.navigationStackNodes, isFrozen: isFrozen)
    }

    /// The address of the page with `node`.
    ///
    /// A page that is not covered is the one of the engine. The navigation can still, or already, be at another one.
    func pageURL(of node: FyreNode) -> URL? {
        navigation.coveredPage(with: node)?.url ?? pageURL
    }

    /// The files of the page with `node`.
    func files(ofPageWith node: FyreNode) -> FyrePageFiles {
        navigation.coveredPage(with: node)?.files ?? pageFiles
    }
}

extension [FyreNode] {
    /// The `<NavigationStack>` with this `id`, or else the first one without any. Without an `id`, the first one.
    @MainActor
    func navigationStack(id preferredID: String?) -> FyreNode? {
        func trimmed(_ id: String?) -> String { id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let preferredID = trimmed(preferredID)
        guard !preferredID.isEmpty else { return first }
        return first { trimmed($0.explicitID) == preferredID } ?? first { trimmed($0.explicitID).isEmpty }
    }
}
