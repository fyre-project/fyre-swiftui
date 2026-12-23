import SwiftUI
import FyreBridge

/// A view that a page has opened in front of itself with `navigationDestination(isPresented:)`.
///
/// When the path of a native stack changes, SwiftUI closes all views that the same modifier of its own has opened. So here
/// they are a part of the path, and stay when another page covers them.
struct FyreOpenedView: Identifiable {
    let id = UUID()
    /// The ``FyreNode/viewID`` of the `<NavigationStack>` that shows it.
    let stackID: FyreNodeID
    /// The element with the modifier.
    var node: FyreNode
    let isPresented: NodeAttributeReference<Bool>
    let destination: ViewReference
    /// Whether the user has closed it. As with a binding in SwiftUI, it stays closed until the page opens it again.
    var isClosed = false
    /// Whether the page has not heard yet that the user has closed it, because it was frozen.
    var owesDismissal = false
}

/// What a native stack shows in front of its first page.
enum FyreStackItem: Hashable {
    case page(NavigationCoordinator.StackEntry)
    case view(FyreOpenedView.ID)
}

extension EnvironmentValues {
    /// The ``FyreNode/viewID`` of the `<NavigationStack>` around a view, if its path is that of the tab.
    @Entry var fyreStackID: FyreNodeID?
}

extension FyreTabSession {
    /// The pages of the history, each with the views that it has opened in this stack.
    func stackItems(in stackID: FyreNodeID) -> [FyreStackItem] {
        openedItems(of: navigation.rootEntry, in: stackID)
            + navigation.path.flatMap { [.page($0)] + openedItems(of: $0, in: stackID) }
    }

    private func openedItems(of entry: NavigationCoordinator.StackEntry?, in stackID: FyreNodeID) -> [FyreStackItem] {
        guard !navigation.openedViews.isEmpty, let root = page(for: entry).root else { return [] }
        return navigation.openedViews
            .filter { $0.stackID == stackID && $0.node.isOnPage(root) && isOpen($0) }
            .map { .view($0.id) }
    }

    /// Whether the page and the user want it open. What a closed view has opened goes with it.
    private func isOpen(_ view: FyreOpenedView) -> Bool {
        guard !view.isClosed, view.isPresented.value(on: view.node) else { return false }
        var node = view.node
        while let parent = node.parent {
            let outer = navigation.openedViews.first {
                $0.node === parent && $0.destination.reference == node.templateName
            }
            if let outer { return isOpen(outer) }
            node = parent
        }
        return true
    }

    /// The user has gone back.
    func setStackItems(_ items: [FyreStackItem], in stackID: FyreNodeID) {
        let removed = Set(stackItems(in: stackID)).subtracting(items)
        guard !removed.isEmpty else { return }
        let path = navigation.path.filter { items.contains(.page($0)) }
        let roots = ([navigation.rootEntry] + path).map { page(for: $0).root }
        for view in navigation.openedViews.reversed() where removed.contains(.view(view.id)) {
            // The others go with their page.
            if roots.contains(where: { $0.map(view.node.isOnPage) == true }) { close(view) }
        }
        if path.count < navigation.path.count { navigation.path = path }
    }

    private func close(_ view: FyreOpenedView) {
        guard let index = navigation.openedViews.firstIndex(where: { $0.id == view.id }) else { return }
        let isFrozen = isFrozen(pageWith: view.node)
        navigation.openedViews[index].isClosed = true
        navigation.openedViews[index].owesDismissal = isFrozen
        letPageReopen(navigation.openedViews[index])
        if !isFrozen { view.isPresented.presentationBinding(node: view.node, session: self).wrappedValue = false }
    }

    private func letPageReopen(_ view: FyreOpenedView) {
        whenReopened({ view.isPresented.value(on: view.node) }, perform: { [weak self] in
            guard let index = self?.navigation.openedViews.firstIndex(where: { $0.id == view.id }) else { return }
            self?.navigation.openedViews[index].isClosed = false
        })
    }

    /// Opens a view in front of its page, or in front of the last one that the page has opened.
    func open(
        _ destination: ViewReference, of node: FyreNode, isPresented: NodeAttributeReference<Bool>, in stackID: FyreNodeID
    ) {
        let roots = [store.root].compactMap(\.self) + navigation.coveredRoots
        navigation.openedViews.removeAll { view in !roots.contains(where: view.node.isOnPage) }
        // One that is closed opens again by itself.
        let isKnown = navigation.openedViews.contains {
            $0.node === node && $0.destination.reference == destination.reference
        }
        guard !isKnown else { return }
        navigation.openedViews.append(
            FyreOpenedView(stackID: stackID, node: node, isPresented: isPresented, destination: destination)
        )
    }

    /// Lets the views that `previous` has opened go on with the new nodes of the page.
    func keepOpenedViews(of previous: FyreNode) {
        let indices = navigation.openedViews.indices.filter { navigation.openedViews[$0].node.isOnPage(previous) }
        guard !indices.isEmpty, let root = store.root else { return }
        var nodes: [FyreNodeID: FyreNode] = [:]
        var stack = [root]
        while let node = stack.popLast() {
            nodes[node.viewID] = node
            stack += node.rawChildren
        }
        for index in indices {
            let view = navigation.openedViews[index]
            guard let node = nodes[view.node.viewID] else { continue }
            navigation.openedViews[index].node = node
            guard view.isClosed else { continue }
            navigation.openedViews[index].isClosed = view.isPresented.value(on: node)
            letPageReopen(navigation.openedViews[index])
            if view.owesDismissal {
                navigation.openedViews[index].owesDismissal = false
                view.isPresented.presentationBinding(node: node, session: self).wrappedValue = false
            }
        }
    }

    /// Whether nobody can use the page with `node` now.
    func isFrozen(pageWith node: FyreNode) -> Bool {
        let top = page(for: navigation.topEntry)
        return top.isFrozen || top.root.map(node.isOnPage) != true
    }
}

private extension FyreNode {
    /// Whether this element is on the page with this root. A view that asks is updated when that changes.
    func isOnPage(_ root: FyreNode) -> Bool {
        var node = self
        while let parent = node.parent {
            guard parent.children.contains(where: { $0 === node }) else { return false }
            node = parent
        }
        return node === root
    }
}

/// A view that a page has opened, as an item of the native stack.
struct FyreOpenedViewContent: View {
    let id: FyreOpenedView.ID
    let session: FyreTabSession

    var body: some View {
        if let view = session.navigation.openedViews.first(where: { $0.id == id }) {
            view.destination
                .modifier(FrozenPage(isFrozen: session.isFrozen(pageWith: view.node)))
                .environment(view.node)
                .environment(\.fyreOuterDepth, view.node.depth)
        }
    }
}
