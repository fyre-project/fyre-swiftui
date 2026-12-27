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
    /// The ID of its root, which says to the engine which document it is.
    let documentID: FyreNodeID
    /// `nil` if another page has come in its place, so that no view shows it any more.
    private(set) var root: FyreNode?
    /// The elements with pages of their own inside, in the order of the document.
    private(set) var containers: [FyreNode]
    /// The same without what is inside, and where they were on the page, if this has no elements any more.
    private var lastContainers: [(place: [String], container: FyreNode)] = []

    /// Nobody can type in a covered page, so it forgets its passwords. The engine still has them.
    init(
        entryKey: String, entryIndex: Int = 0, url: URL? = nil, files: FyrePageFiles = FyrePageFiles(), root: FyreNode
    ) {
        self.entryKey = entryKey
        self.entryIndex = entryIndex
        self.url = url
        self.files = files
        self.root = root
        documentID = root.id
        var containers: [FyreNode] = []
        var stack = [root]
        while let node = stack.popLast() {
            node.hideSecrets()
            if node.isNavigationContainer { containers.append(node) }
            stack.append(contentsOf: node.rawChildren.reversed())
        }
        self.containers = containers
    }

    /// The engine sends the elements again if the user comes back, but only the client knows the files, the tabs and the columns.
    mutating func dropElements() {
        guard root != nil else { return }
        lastContainers = containers.map { ($0.place, $0.copyWithoutChildren(parent: nil)) }
        (root, containers) = (nil, [])
    }

    /// The tabs and columns that the user has chosen, by the places of their elements.
    var choices: [(place: [String], container: FyreNode)] { containers.map { ($0.place, $0) } + lastContainers }

    var kind: FyrePageKind {
        FyreShownPage(root: root, containers: containers.filter { !$0.isInHiddenElement }, isFrozen: true).kind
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
    /// Its ``kind`` when it still had elements.
    var lastKind: FyrePageKind?
}

/// Whether a page has a stack, tabs or columns. That decides in which native stack it is, and whether it has a bar.
enum FyrePageKind: String, Codable {
    case plain
    /// A `<NavigationStack>` that stands for the one of the client.
    case stack
    case tabs
    /// Columns, or stacks further inside.
    case ownStacks
}

extension FyreTabSession {
    func page(for entry: NavigationCoordinator.StackEntry?) -> FyreShownPage {
        let entry = entry.map(navigation.current)
        func shown(_ root: FyreNode?, _ containers: [FyreNode], isFrozen: Bool) -> FyreShownPage {
            FyreShownPage(root: root, containers: containers.filter { !$0.isInHiddenElement }, isFrozen: isFrozen)
        }
        if let page = entry.flatMap({ navigation.coveredPage(for: $0.entryKey) }), let root = page.root {
            return shown(root, page.containers, isFrozen: true)
        }
        let isFrozen = entry != nil && entry != navigation.topEntry
        let committedKey = navigation.activeCommittedEntryKey
        guard entry == nil || committedKey == nil || committedKey == entry?.entryKey else {
            if let page = navigation.leavingPages.first(where: { $0.entryKey == entry?.entryKey }), let root = page.root {
                return shown(root, page.containers, isFrozen: true)
            }
            // On a screen whose page is on its way, the user can try again.
            return FyreShownPage(
                root: nil, containers: [], isFrozen: entry != navigation.nextScreen?.entry, lastKind: entry.flatMap { navigation.lastKinds[$0.entryKey] }
            )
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
              let node = shownPage(at: place).innerStack(stack.id) else { return false }
        let isInUse = navigation.nextScreen?.stackID.map { $0 == stack.id } ?? (navigation.frontEntry(of: place) == last)
        return !isInUse && node.isInSelectedTab && !node.isInSidebar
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

    var kind: FyrePageKind {
        if let lastKind { return lastKind }
        let tags = containers.filter(\.isInPlace).map(\.tagName)
        if !innerStacks().isEmpty || tags.contains("NavigationSplitView") { return .ownStacks }
        if clientStack != nil { return .stack }
        return tags.contains("TabView") ? .tabs : .plain
    }

    /// Whether no other native stack can have the page, because it has stacks or columns of its own.
    ///
    /// Tabs count too if there is no page to go back to: then they look as in an app that starts with them.
    func standsAlone(isFirst: Bool) -> Bool {
        switch kind {
        case .plain, .stack: false
        case .tabs: isFirst
        case .ownStacks: true
        }
    }

    func innerStack(_ id: FyreNodeID) -> FyreNode? { navigationStacks.first { $0.viewID == id } }

    func takeSelectedTabs(from previous: FyreShownPage) {
        guard root !== previous.root else { return }
        for tabView in containers where tabView.tagName == "TabView" {
            previous.containers.first { $0.viewID == tabView.viewID }.map(tabView.takeChoice)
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

    /// Says where one of these stacks is, so that it can be found on another page.
    func description(of stack: FyreNode, in stacks: [FyreNode]) -> FyreStackOnPage {
        let tags = stack.place
        // Several stacks can be in the same tags, side by side.
        let position = stacks.filter { $0.place == tags }.firstIndex { $0 === stack } ?? 0
        return FyreStackOnPage(id: stack.viewID, explicitID: stack.explicitID, tags: tags, position: position)
    }

    /// The one of these stacks that is the same as on another page. One with the same `id` counts more than one at the same place.
    func stack(sameAs other: FyreStackOnPage, in stacks: [FyreNode]) -> FyreNode? {
        let found = stacks.filter { description(of: $0, in: stacks).isSame(as: other) }
        return found.first { $0.explicitID != nil && $0.explicitID == other.explicitID } ?? found.first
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
    var isInSelectedTab: Bool { hiddenTabs.isEmpty }

    /// Lets every `<TabView>` around this element show the tab with it.
    func selectTabs() {
        for (tabView, tab) in hiddenTabs {
            tabView.shownTab = tab
            tabView.stateOfEngine = tabView.stateOfEngine ?? tabView.controlState
            tabView.controlState = .selection(values: [tab])
        }
    }

    /// The tabs with this element that are not chosen, by their values.
    private var hiddenTabs: [(tabView: FyreNode, tab: String)] {
        var hidden: [(FyreNode, String)] = []
        var tab: FyreNode?
        for node in ancestors {
            if node.tagName == "TabView", let value = tab.map(TabView.tabValue), value != TabView.shownTab(of: node) {
                hidden.append((node, value))
            }
            if node.tagName != "TabSection" { tab = node }
        }
        return hidden
    }
}
