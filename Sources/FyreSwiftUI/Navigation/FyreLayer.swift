import FyreBridge

/// A native stack of the client.
enum FyreStackID: Hashable {
    /// The one that a `<NavigationStack>` further inside of a page stands for, by its ``FyreNode/viewID``.
    case element(FyreNodeID)
    /// The one that the client keeps around the pages. `above` is the page below it that stands alone, if there is one.
    case client(above: NavigationCoordinator.StackEntry.ID?)
}

/// One of the parts that the client shows in front of each other.
///
/// SwiftUI cannot show a stack inside of another one. Both would then share one path, show the wrong page or crash. So a
/// page with stacks of its own is in no other stack. It stands alone, and what covers it is in a stack in front of it.
struct FyreLayer: Identifiable {
    enum ID: Hashable {
        case page(NavigationCoordinator.StackEntry.ID?)
        case stack(above: NavigationCoordinator.StackEntry.ID?)
    }

    enum Content {
        case page(NavigationCoordinator.StackEntry?)
        case stack([NavigationCoordinator.StackEntry])
    }

    let id: ID
    var content: Content

    var isEmpty: Bool {
        if case .stack(let path) = content, case .stack(above: .some) = id { path.isEmpty } else { false }
    }
}

extension FyreTabSession {
    /// The layers of the pages, without sheets and covers. The last one is in front.
    var layers: [FyreLayer] {
        let first = navigation.rootEntry
        var layers: [FyreLayer] = []
        if standsAlone(first, isFirst: true) {
            layers.append(FyreLayer(id: .page(first?.id), content: .page(first)))
            layers.append(FyreLayer(id: .stack(above: first?.id ?? ""), content: .stack([])))
        } else {
            layers.append(FyreLayer(id: .stack(above: nil), content: .stack([])))
        }
        for entry in navigation.path {
            if standsAlone(entry, isFirst: false) {
                layers.append(FyreLayer(id: .page(entry.id), content: .page(entry)))
                layers.append(FyreLayer(id: .stack(above: entry.id), content: .stack([])))
            } else if case .stack(let path) = layers[layers.count - 1].content {
                layers[layers.count - 1].content = .stack(path + [entry])
            }
        }
        return layers
    }

    /// Whether a page has stacks or columns of its own. Tabs do too if there is no page to go back to: then they look as in
    /// an app that starts with them.
    private func standsAlone(_ entry: NavigationCoordinator.StackEntry?, isFirst: Bool) -> Bool {
        if isInStackOfApp == true { return false }
        let page = entry.map(shownPage(at:)) ?? page(for: nil)
        if !page.innerStacks.isEmpty { return true }
        return page.containers.contains { container in
            container.tagName == "NavigationSplitView"
                || container.tagName == "TabView" && isFirst && page.clientStack == nil
        }
    }

    /// Leaves a page that stands alone.
    func goBack(from entry: NavigationCoordinator.StackEntry) {
        guard let index = navigation.path.firstIndex(of: entry) else { return }
        navigation.path.removeSubrange(index...)
    }
}
