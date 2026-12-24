import FyreBridge

/// A native stack that shows pages.
enum FyreStackID: Hashable {
    /// The one that a `<NavigationStack>` further inside of a page stands for, by its ``FyreNode/viewID``.
    case element(FyreNodeID)
    /// One that the client keeps around the pages. It begins with the page at this position, or in front of the page before
    /// that if that one stands alone.
    case client(from: Int)
    /// The one of the app around the `FyreView`. It has all pages.
    case app
}

/// One of the parts that the client shows in front of each other.
///
/// SwiftUI cannot show a stack inside of another one. Both would then share one path, show the wrong page or crash. So a
/// page with stacks of its own is in no other stack. It stands alone, and what covers it is in a stack in front of it.
///
/// A layer is known by the position of its page. So another page at the same place does not slide in.
enum FyreLayer: Hashable {
    case page(Int)
    case stack(from: Int)

    var position: Int {
        switch self {
        case .page(let position), .stack(let position): position
        }
    }
}

extension FyreTabSession {
    /// The first page, which can come before the engine has named it, and those in front of it. Sheets and covers do not
    /// count.
    var pages: [NavigationCoordinator.StackEntry?] { [navigation.rootEntry] + navigation.path }

    /// The layers with these pages. The last one is in front.
    var layers: [FyreLayer] {
        let pages = pages
        let alone = pages.indices.filter { standsAlone(pages[$0], isFirst: $0 == 0) }
        return (alone.first == 0 ? [] : [.stack(from: 0)]) + alone.flatMap { [.page($0), .stack(from: $0 + 1)] }
    }

    /// The layer that the user sees.
    var layerInFront: FyreLayer? { layers.last { !isEmpty($0) } }

    /// Whether a layer lets the user see the one behind it.
    private func isEmpty(_ layer: FyreLayer) -> Bool {
        guard case .stack(let start) = layer, start > 0 else { return false }
        return stackItems(in: .client(from: start)).isEmpty
    }

    /// The pages of a stack of the client, without the first page of all.
    func path(from start: Int) -> [NavigationCoordinator.StackEntry] {
        Array(navigation.path.dropFirst(max(0, start - 1)).prefix { !standsAlone($0, isFirst: false) })
    }

    private func standsAlone(_ entry: NavigationCoordinator.StackEntry?, isFirst: Bool) -> Bool {
        shownPage(at: entry).standsAlone(isFirst: isFirst)
    }

    /// Whether a swipe, or the button of a remote, leaves a page that stands alone. The stacks inside of it come first.
    func canGoBack(from entry: NavigationCoordinator.StackEntry?) -> Bool {
        guard let entry, entry == navigation.topPlace else { return false }
        let page = shownPage(at: entry)
        guard let stack = page.stackInUse(lastUsed: nil, in: page.innerStacks()) else { return true }
        return stackItems(in: .element(stack.viewID)).isEmpty
    }

    /// Leaves a page, and with it all in front of it.
    func goBack(from entry: NavigationCoordinator.StackEntry) {
        guard let index = navigation.path.firstIndex(of: entry) else { return }
        navigation.path.removeSubrange(index...)
    }
}
