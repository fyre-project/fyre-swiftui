import Foundation
import FyreBridge

/// A page that another one covers. It keeps its nodes, and so SwiftUI keeps its views, until the user comes back.
@MainActor
struct FyreCoveredPage {
    let entryKey: String
    let entryIndex: Int
    let url: URL?
    /// The page gets them back when the user returns.
    let files: FyrePageFiles
    let root: FyreNode
    /// The elements with pages of their own inside, in the order of the document.
    let containers: [FyreNode]

    /// Nobody can type in a covered page, so it forgets its passwords. The engine still has them.
    init(
        entryKey: String, entryIndex: Int = 0, url: URL? = nil, files: FyrePageFiles = FyrePageFiles(), root: FyreNode
    ) {
        self.entryKey = entryKey
        self.entryIndex = entryIndex
        self.url = url
        self.files = files
        self.root = root
        var containers: [FyreNode] = []
        var stack = [root]
        while let node = stack.popLast() {
            node.hideSecrets()
            if node.isNavigationContainer { containers.append(node) }
            stack.append(contentsOf: node.rawChildren.reversed())
        }
        self.containers = containers
    }
}

/// What the views of a history entry show.
@MainActor
struct FyreShownPage {
    /// `nil` if the page has to come from the engine first.
    let root: FyreNode?
    /// The elements with pages of their own inside, without those that are hidden.
    let containers: [FyreNode]
    /// Whether nobody can use the page, because another one covers it or because the engine is not there yet.
    let isFrozen: Bool
}

extension FyreTabSession {
    func page(for entry: NavigationCoordinator.StackEntry?) -> FyreShownPage {
        func shown(_ root: FyreNode?, _ containers: [FyreNode], isFrozen: Bool) -> FyreShownPage {
            FyreShownPage(root: root, containers: containers.filter { !$0.isInHiddenElement }, isFrozen: isFrozen)
        }
        if let page = entry.flatMap({ navigation.coveredPage(for: $0.id) }) {
            return shown(page.root, page.containers, isFrozen: true)
        }
        let isFrozen = entry != nil && entry != navigation.topEntry
        let committedKey = navigation.activeCommittedEntryKey
        guard entry == nil || committedKey == nil || committedKey == entry?.id else {
            return shown(nil, [], isFrozen: true)
        }
        return shown(store.root, store.navigationContainers, isFrozen: isFrozen)
    }

    /// The page that a sheet, a cover or an entry of the client's own stack shows now. `nil` stands for the first page before
    /// the engine has named it.
    func shownPage(at place: NavigationCoordinator.StackEntry?) -> FyreShownPage {
        page(for: place.map(navigation.frontEntry))
    }

    /// The page that would be in front without sheets and covers.
    var pageBelowSheets: FyreShownPage { shownPage(at: navigation.path.last ?? navigation.rootEntry) }

    /// The page on the screen that has this inner stack.
    func page(withInnerStack id: FyreNodeID) -> FyreShownPage? {
        let places: [NavigationCoordinator.StackEntry?] = navigation.places.isEmpty ? [nil] : navigation.places
        return places.lazy.map(self.shownPage(at:)).first { $0.innerStack(id) != nil }
    }

    /// Whether a stack shows only its last page, without a way back.
    ///
    /// All stacks in a window of macOS share one toolbar, and a second back button in it ends the app. So of stacks that are
    /// next to each other, only the one that the user is in has one. A stack in a sidebar never has one there.
    func hidesPath(of stack: FyreInnerStack) -> Bool {
        #if os(macOS)
        guard let last = stack.path.last, let place = navigation.places.first(where: { $0.id == stack.placeID }),
              navigation.frontEntry(of: place) != last, let node = shownPage(at: place).innerStack(stack.id) else { return false }
        return node.isInSelectedTab && !node.isInSidebar
        #else
        return false
        #endif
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

extension FyreNode {
    /// The outermost element of this page, if that is a `<NavigationStack>`.
    ///
    /// What shows nothing itself does not count: `<body>`, a group, and an element without a view, whose children are drawn in its
    /// place. That does not depend on its style, which can change at any time, and applies to this page as that of the stack does.
    func outermostStack(hasView: (String) -> Bool) -> FyreNode? {
        var node = self
        while node.isGroup || node.tagName == "NamespaceContext" || !hasView(node.tagName) {
            let children = node.renderableNonTemplateChildren()
            guard children.count == 1 else { return nil }
            node = children[0]
        }
        return node.tagName == "NavigationStack" ? node : nil
    }
}

extension FyreShownPage {
    /// The `<NavigationStack>` that stands for the stack that the client keeps around every page: the one that was the
    /// outermost element when it came.
    ///
    /// Another stack, tabs or columns that a script puts next to it need a page that stands alone.
    var clientStack: FyreNode? {
        guard let stack = navigationStacks.first(where: { $0.isClientStack == true }) else { return nil }
        let isAlone = containers.allSatisfy { $0.ancestors.contains { $0 === stack } || !$0.isInPlace }
        return isAlone ? stack : nil
    }

    var navigationStacks: [FyreNode] { containers.filter { $0.tagName == "NavigationStack" } }

    /// The `<NavigationStack>`s that are native ones: those further inside, and on a sheet the outermost, too.
    ///
    /// SwiftUI cannot show a stack inside of another one, so one that is in another of them does not count. Neither do those
    /// in what the page opens.
    func innerStacks(isOnSheet: Bool = false) -> [FyreNode] {
        let clientStack = isOnSheet ? nil : clientStack
        let stacks = navigationStacks.filter { $0 !== clientStack && $0.isInPlace }
        return stacks.filter { stack in !stack.ancestors.dropFirst().contains { other in stacks.contains { $0 === other } } }
    }

    /// Whether no other native stack can have the page, because it has stacks or columns of its own.
    ///
    /// Tabs count too if there is no page to go back to: then they look as in an app that starts with them.
    func standsAlone(isFirst: Bool) -> Bool {
        if !innerStacks().isEmpty { return true }
        return containers.contains { container in
            let isAlone = container.tagName == "NavigationSplitView"
                || container.tagName == "TabView" && isFirst && clientStack == nil
            return isAlone && container.isInPlace
        }
    }

    func innerStack(_ id: FyreNodeID) -> FyreNode? { navigationStacks.first { $0.viewID == id } }

    func takeSelectedTabs(from previous: FyreShownPage) {
        guard root !== previous.root else { return }
        for tabView in containers where tabView.tagName == "TabView" {
            previous.containers.first { $0.viewID == tabView.viewID }.map(tabView.takeSelectedTab)
        }
    }

    /// The stack that the user is in: the one with the element that was used last, or else the one in the selected tab, or
    /// else the first one.
    func stackInUse(lastUsed node: FyreNode?, in stacks: [FyreNode]) -> FyreNode? {
        if let node, node.root === root, let stack = node.ancestors.first(where: { ancestor in
            stacks.contains { $0 === ancestor }
        }) {
            return stack
        }
        return stacks.first(where: \.isInSelectedTab) ?? stacks.first
    }

    /// The stack that is at the same place as `other` on the page before: the one with the same `id`, or in the same tags
    /// and tabs.
    func stack(atPlaceOf other: FyreNode, among others: [FyreNode], in stacks: [FyreNode]) -> FyreNode? {
        if let id = other.explicitID, let stack = stacks.first(where: { $0.explicitID == id }) { return stack }
        let place = other.place
        // Several stacks can be in the same tags, side by side.
        let position = others.filter { $0.place == place }.firstIndex { $0 === other } ?? 0
        let candidates = stacks.filter { $0.place == place }
        guard position < candidates.count else { return nil }
        let stack = candidates[position]
        return stack.explicitID == nil || other.explicitID == nil ? stack : nil
    }
}

extension FyreNode {
    var isNavigationContainer: Bool {
        kind == .element && ["NavigationStack", "NavigationSplitView", "TabView"].contains(tagName)
    }
}

extension FyreNode {
    /// This element and all around it.
    var ancestors: some Sequence<FyreNode> { sequence(first: self, next: \.parent) }

    /// Whether the page shows this element where it is, and not in a sheet, a popover or a view that it opens.
    var isInPlace: Bool {
        !ancestors.contains { $0.templateName != nil && !["NavigationSplitView", "Tab"].contains($0.parent?.tagName) }
    }

    /// The tags around an element, and the values of the tabs.
    var place: [String] {
        ancestors.map { node in
            guard node.tagName == "Tab" else { return node.tagName }
            let position = node.parent?.children.filter(\.isRenderableInContainer).firstIndex { $0 === node } ?? 0
            return "Tab \(TabView.explicitValue(ofTab: node) ?? "#\(position)")"
        }
    }

    /// Whether this element is in the first column of a `<NavigationSplitView>`.
    var isInSidebar: Bool {
        ancestors.contains { column in
            guard let splitView = column.parent, splitView.tagName == "NavigationSplitView" else { return false }
            if splitView.hasTemplate("sidebar") { return column.templateName == "sidebar" }
            if splitView.hasTemplate("content") || splitView.hasTemplate("detail") { return column.templateName == nil }
            return NavigationSplitView.positionalChildren(for: splitView).first === column
        }
    }

    /// Whether every `<TabView>` around this element shows the tab with it.
    var isInSelectedTab: Bool {
        var tab: FyreNode?
        for node in ancestors {
            if node.tagName == "TabView", let tab, TabView.tabValue(for: tab) != TabView.shownTab(of: node) { return false }
            if node.tagName != "TabSection" { tab = node }
        }
        return true
    }
}
