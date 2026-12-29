import SwiftUI
import FyreBridge

/// A view that a page has opened in front of itself: with `navigationDestination(isPresented:)`, or with a
/// `<NavigationLink>` around its `destination`.
///
/// When the path of a native stack changes, SwiftUI closes all views that the same modifier of its own has opened. So here
/// they are a part of the path, and stay when another page covers them.
struct FyreOpenedView: Identifiable {
    struct ID: Hashable {
        /// The ``FyreNode/viewID`` of the element that has opened it.
        let nodeID: FyreNodeID
        let template: String

        @MainActor
        init(of node: FyreNode, template: String) {
            nodeID = node.viewID
            self.template = template
        }
    }

    let id: ID
    var stackID: FyreStackID
    /// The element that has opened it.
    var node: FyreNode
    /// `nil` for a link: only the user closes its view.
    let isPresented: NodeAttributeReference<Bool>?
    let destination: ViewReference
    /// Whether the user has closed it. As with a binding in SwiftUI, it stays closed until the page opens it again.
    var isClosed = false
    /// Whether the page has not heard yet that the user has closed it, because it was frozen.
    var owesDismissal = false

    /// Whether the page and the user want it open.
    @MainActor
    var isOpen: Bool { !isClosed && isPresented?.value(on: node) != false }
}

/// What a native stack shows in front of its first page.
enum FyreStackItem: Hashable {
    case page(NavigationCoordinator.StackEntry)
    case view(FyreOpenedView.ID)

    /// What ``FyreTabSession/registerMountedDestination(_:)`` counts.
    var mountKey: String {
        switch self {
        case .page(let entry): entry.id
        case .view(let id): "\(id.nodeID):\(id.template)"
        }
    }
}

/// The native stack that shows what the elements of a page open.
struct FyreNearestStack: Equatable {
    let id: FyreStackID
    /// Whether it is around the elements. Otherwise it is in front of their page.
    var isAround = true

    /// Whether a `NavigationLink` can add an item to its path.
    var takesItems: Bool { isAround && id != .app }
}

extension EnvironmentValues {
    /// `nil` where SwiftUI alone shows what opens, for example on a sheet or in a column without a stack.
    @Entry var fyreNearestStack: FyreNearestStack?
    /// The stack of the columns around an element. On an iPhone, they share one.
    @Entry var fyreStackOfColumns: NativeStack?
    /// In a stack of the app, the one of the page that has opened this one.
    @Entry var fyreStackBelow: NativeStack?
    #if os(macOS)
    /// The shared stack coordinator for inner stacks that share one window toolbar on a Mac (#504).
    @Entry var fyreToolbarStack: NativeStack?
    #endif
}

extension FyreTabSession {
    /// The pages in a native stack, each with the views that it has opened there.
    func stackItems(in stackID: FyreStackID) -> [FyreStackItem] {
        let (first, path) = pages(in: stackID)
        let next = nextScreen(in: stackID).map { [FyreStackItem.page($0.entry)] } ?? []
        return openedItems(of: first, in: stackID) + path.flatMap { [.page($0.entry)] + openedItems(of: $0.page, in: stackID) } + next
    }

    /// The first page in a native stack, and those in front of it.
    private func pages(
        in stackID: FyreStackID
    ) -> (first: FyreShownPage?, path: [(entry: NavigationCoordinator.StackEntry, page: FyreShownPage)]) {
        switch stackID {
        case .element(let id):
            guard let stack = navigation.innerStack(id) else { return (page(withInnerStack: id), []) }
            if stack.path.last != nil, hidesPath(of: stack) { return (nil, []) }
            return (page(for: stack.first), stack.path.map { ($0, page(for: $0)) })
        case .client(let start):
            // While a stack slides out, SwiftUI still asks what is in it.
            guard let first = pages.dropFirst(max(0, start - 1)).first else { return (nil, []) }
            return (shownPage(at: first), path(from: start).map { ($0, shownPage(at: $0)) })
        case .app:
            return (shownPage(at: navigation.rootEntry), navigation.path.map { ($0, shownPage(at: $0)) })
        }
    }

    private func openedItems(of page: FyreShownPage?, in stackID: FyreStackID) -> [FyreStackItem] {
        guard !navigation.openedViews.isEmpty, let root = page?.root else { return [] }
        return navigation.openedViews
            .filter { $0.stackID == stackID && $0.node.isOnPage(root) && isOpen($0) }
            .map { .view($0.id) }
    }

    /// Whether a view shows. What a closed view has opened goes with it.
    private func isOpen(_ view: FyreOpenedView) -> Bool {
        guard view.isOpen else { return false }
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
    func setStackItems(_ items: [FyreStackItem], in stackID: FyreStackID) {
        let shown = Set(stackItems(in: stackID))
        for case .view(let id) in items where !shown.contains(.view(id)) { openLink(id, in: stackID) }
        let removed = shown.subtracting(items)
        guard !removed.isEmpty else { return }
        if let next = navigation.nextScreen, removed.contains(.page(next.entry)) { leaveNextScreen() }
        let (first, path) = pages(in: stackID)
        let left = path.filter { items.contains(.page($0.entry)) }
        let roots = [first?.root] + left.map(\.page.root)
        for view in navigation.openedViews.reversed() where removed.contains(.view(view.id)) {
            // The others go with their page.
            if roots.contains(where: { $0.map(view.node.isOnPage) == true }) { close(view) }
        }
        guard left.count < path.count else { return }
        switch stackID {
        case .element(let id): navigation.goBack(inInnerStack: id, to: left.count)
        case .client, .app: goBack(from: path[left.count].entry)
        }
    }

    private func close(_ view: FyreOpenedView) {
        guard let index = navigation.openedViews.firstIndex(where: { $0.id == view.id }) else { return }
        guard let isPresented = view.isPresented else {
            navigation.openedViews.remove(at: index)
            return
        }
        let isFrozen = isFrozen(pageWith: view.node)
        navigation.openedViews[index].isClosed = true
        navigation.openedViews[index].owesDismissal = isFrozen
        letPageReopen(navigation.openedViews[index])
        if !isFrozen { isPresented.presentationBinding(node: view.node, session: self).wrappedValue = false }
    }

    private func letPageReopen(_ view: FyreOpenedView) {
        whenReopened({ view.isPresented?.value(on: view.node) == true }, perform: { [weak self] in
            guard let index = self?.navigation.openedViews.firstIndex(where: { $0.id == view.id }) else { return }
            self?.navigation.openedViews[index].isClosed = false
        })
    }

    /// Opens a view in front of its page, or in front of the last one that the page has opened.
    func open(
        _ destination: ViewReference, of node: FyreNode, isPresented: NodeAttributeReference<Bool>, in stackID: FyreStackID
    ) {
        open(FyreOpenedView(
            id: .init(of: node, template: destination.reference ?? ""), stackID: stackID, node: node, isPresented: isPresented,
            destination: destination
        ))
    }

    /// The user has tapped a `<NavigationLink>` that has its destination inside.
    func openLink(_ id: FyreOpenedView.ID, in stackID: FyreStackID) {
        finishTyping()
        var stack = [store.root].compactMap(\.self)
        while let node = stack.popLast() {
            guard node.viewID != id.nodeID else {
                let destination = ViewReference(reference: id.template)
                open(FyreOpenedView(id: id, stackID: stackID, node: node, isPresented: nil, destination: destination))
                return
            }
            stack += node.rawChildren
        }
    }

    private func open(_ view: FyreOpenedView) {
        let roots = [store.root].compactMap(\.self) + navigation.coveredRoots
        navigation.openedViews.removeAll { view in !roots.contains(where: view.node.isOnPage) }
        if let index = navigation.openedViews.firstIndex(where: { $0.id == view.id }) {
            // One that is closed opens again by itself.
            navigation.openedViews[index].stackID = view.stackID
        } else {
            navigation.openedViews.append(view)
        }
    }

    /// Lets the views that `previous` has opened go on with the new nodes of the page. Those that are in `stack` stay with
    /// the old ones.
    func keepOpenedViews(of previous: FyreNode, exceptIn stack: FyreNode? = nil) {
        let indices = navigation.openedViews.indices.filter { navigation.openedViews[$0].node.isOnPage(previous) }
        guard !indices.isEmpty, let root = store.root else { return }
        var nodes: [FyreNodeID: FyreNode] = [:]
        var next = [root]
        while let node = next.popLast() {
            nodes[node.viewID] = node
            if node !== stack { next += node.rawChildren }
        }
        for index in indices {
            let view = navigation.openedViews[index]
            guard let node = nodes[view.node.viewID] else { continue }
            navigation.openedViews[index].node = node
            guard view.isClosed else { continue }
            navigation.openedViews[index].isClosed = view.isPresented?.value(on: node) == true
            letPageReopen(navigation.openedViews[index])
            if view.owesDismissal {
                navigation.openedViews[index].owesDismissal = false
                view.isPresented?.presentationBinding(node: node, session: self).wrappedValue = false
            }
        }
    }

    /// Another page has come in place of `previous`. What that has opened closes, unless the next page wants to show it, too.
    func takeOpenedViewsInPlace(from previous: FyreNode) {
        let nodes = store.root?.nodesOfPage.values.map { ($0.viewID, $0) } ?? []
        let elements = Dictionary(nodes, uniquingKeysWith: { first, _ in first })
        navigation.openedViews = navigation.openedViews.compactMap { view in
            guard view.node.isOnPage(previous) else { return view }
            guard view.isPresented != nil, let node = elements[view.node.viewID] else { return nil }
            return FyreOpenedView(
                id: view.id, stackID: view.stackID, node: node, isPresented: view.isPresented, destination: view.destination
            )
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

extension View {
    /// For all that `node` opens in front of its page.
    func opened(by node: FyreNode) -> some View { modifier(OpenedByElement(opener: node)) }
}

/// SwiftUI shows what an element opens in another place, where it may lose what is around the element. For the page, it is still
/// inside of the element: disabled with everything around that, and in the language and the direction of the page.
private struct OpenedByElement: ViewModifier {
    let opener: FyreNode

    func body(content: Content) -> some View {
        content
            .disabled(opener.ancestors.contains(where: \.isDisabled))
            .modifier(PageLanguage(page: opener.ancestors.first { $0.tagName == "body" }))
            .environment(\.fyreOpener, opener)
    }
}

/// A view that a page has opened, as an item of the native stack.
struct FyreOpenedViewContent: View {
    let id: FyreOpenedView.ID
    let session: FyreTabSession

    var body: some View {
        if let view = session.navigation.openedViews.first(where: { $0.id == id }) {
            ViewOfElement(view: view, session: session, isFrozen: session.isFrozen(pageWith: view.node))
        }
    }
}

/// What an element of a page shows outside of it, in a native stack.
struct ViewOfElement: View {
    let view: FyreOpenedView
    let session: FyreTabSession
    let isFrozen: Bool

    var body: some View {
        elementsAroundStack.reduce(AnyView(content)) { AnyView($0.modifier(InheritedStyle(node: $1))) }
            .modifier(FrozenPage(isFrozen: isFrozen))
    }

    private var content: some View {
        SwiftUI.VStack { view.destination }.environment(view.node).opened(by: view.node)
    }

    /// The elements around the stack of the client, from the inside to the outside: the `<NavigationStack>` that stands for it and all that
    /// is around that, or else the `<body>`. What is around any other stack, SwiftUI knows itself.
    private var elementsAroundStack: [FyreNode] {
        if case .element = view.stackID { return [] }
        return view.node.ancestors
            .drop { $0.isClientStack != true && $0.tagName != "body" }
            .filter { $0.tagName == "body" || session.engine.registry.hasView(for: $0.tagName) }
    }
}

/// Gives a view in a stack what SwiftUI would hand to it from the style of `node`, which is around the stack.
private struct InheritedStyle: ViewModifier {
    let node: FyreNode

    @Environment(\.fyreContext) private var fyreContext

    func body(content: Content) -> some View {
        let style = fyreContext.modifierParser?.parse(for: node).viewModifiers.modifiers ?? []
        let inherited = style.filter { fyreContext.engine?.registry.isInherited($0.modifier) == true }
        content
            .modifier(SlottedModifiers(modifiers: inherited[...], viewState: [], room: .environment))
            .environment(node)
            .environment(\.fyreContext, fyreContext.withNode(node))
    }
}
