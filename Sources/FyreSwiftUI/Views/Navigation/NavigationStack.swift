//
//  NavigationStack.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// A `<NavigationStack>` further inside of a page, for example in a tab, or the one of a sheet. The outermost one of any
/// other page stands for the stack that the client keeps around every page, ``ClientNavigationStack``.
struct NavigationStack: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreStackID) private var stackID

    var body: some View {
        if let session = session ?? fyreContext.session, session.isInStackOfApp == true, stackID != nil {
            // All pages open in the stack of the app.
            node.childrenViews()
        } else if let session = session ?? fyreContext.session {
            CoordinatedNavigationStack(
                session: session, id: .element(node.viewID), fyreNamespace: fyreNamespace ?? fyreContext.namespace
            ) {
                InnerPageView(session: session, entry: nil, stackID: node.viewID, node: node)
            } page: { entry in
                InnerPageView(session: session, entry: entry, stackID: node.viewID, node: nil)
            }
        } else {
            let _ = FyreDiagnostics.emit(
                code: .env001,
                message: "<NavigationStack> rendered without FyreTabSession in SwiftUI environment — falling back to static children.",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                dedupeKey: "navstack-no-session:\(node.id)",
                deferSessionRecord: true
            )
            node.childrenViews()
        }
    }
}

/// A native stack with the pages of the tab and the views that they have opened.
struct CoordinatedNavigationStack<Root: View, Page: View>: View {
    let session: FyreTabSession
    let id: FyreStackID
    let fyreNamespace: Namespace.ID?
    @ViewBuilder let root: Root
    @ViewBuilder let page: (NavigationCoordinator.StackEntry) -> Page

    var body: some View {
        // Read here, so that SwiftUI follows it.
        let _ = session.stackItems(in: id)
        let items = Binding(
            get: { session.stackItems(in: id) },
            set: { session.setStackItems($0, in: id) }
        )
        SwiftUI.NavigationStack(path: items) {
            inThisStack(root)
                .navigationDestination(for: FyreStackItem.self) { item in
                    inThisStack(
                        SwiftUI.Group {
                            switch item {
                            case .page(let entry): page(entry)
                            case .view(let id): FyreOpenedViewContent(id: id, session: session)
                            }
                        }
                        .modifier(StackItemView(session: session, stackID: id, item: item))
                    )
                }
        }
    }

    private func inThisStack(_ content: some View) -> some View {
        content
            .environment(\.fyreStackID, id)
            .fyreSessionEnvironment(session, namespace: fyreNamespace)
    }
}

/// Says what the client's own stack shows, and shows sheets in front of it.
struct StackItemView: ViewModifier {
    let session: FyreTabSession
    let stackID: FyreStackID
    let item: FyreStackItem

    func body(content: Content) -> some View {
        if case .client = stackID {
            content
                .onAppear { session.noteDestinationMounted(entryID: item.mountKey) }
                .onDisappear { session.noteDestinationUnmounted(entryID: item.mountKey) }
                .modifier(FyreModalPresenter(session: session, item: item))
        } else {
            content
        }
    }
}

/// What a page has in an inner stack.
///
/// Its structure does not depend on whether another page covers it. Otherwise SwiftUI would build its views again.
private struct InnerPageView: View {
    let session: FyreTabSession
    /// `nil` stands for the first page.
    let entry: NavigationCoordinator.StackEntry?
    let stackID: FyreNodeID
    /// The stack itself, which has the elements of the first page until the user opens another one.
    let node: FyreNode?

    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreEntryToLeave) private var entryToLeave

    var body: some View {
        let shownEntry = entry ?? firstEntry
        let page = shownEntry.map { session.page(for: $0) }
        SwiftUI.Group {
            if let stack = page?.innerStack(stackID) ?? node {
                stack.childrenViews()
            } else {
                SwiftUI.Color.clear
            }
        }
        .environment(\.fyreEntryToLeave, nil)
        .toolbar { FyreBackButton(entry: entry == nil ? entryToLeave : nil, session: session) }
        .modifier(FrozenPage(isFrozen: page?.isFrozen ?? isFrozenSnapshot))
        .modifier(ComesBackWhenTapped(isLeft: isLeft, stackID: stackID, session: session))
    }

    private var firstEntry: NavigationCoordinator.StackEntry? {
        guard let stack = session.navigation.innerStack(stackID) else { return nil }
        return session.hidesPath(of: stack) ? stack.path.last : stack.first
    }

    /// Whether this is the page in front of its stack, but the engine has left it for one in another stack.
    private var isLeft: Bool {
        guard let entry = entry ?? firstEntry, let stack = session.navigation.innerStack(stackID), stack.path.last == entry else {
            return false
        }
        return session.navigation.topPlace?.id == stack.placeID && session.navigation.topEntry != entry
    }
}

/// Two stacks can be next to each other, each with another page. The engine only has one of them. The other one comes back
/// as soon as the user touches it.
private struct ComesBackWhenTapped: ViewModifier {
    let isLeft: Bool
    let stackID: FyreNodeID
    let session: FyreTabSession

    func body(content: Content) -> some View {
        content.overlay {
            if isLeft {
                SwiftUI.Color.clear.contentShape(.rect).onTapGesture { session.useInnerStack(stackID) }
            }
        }
    }
}

/// The page that belongs to an entry of the client's own stack.
struct ClientPageView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry?

    var body: some View {
        let page = entry.map(session.shownPage(at:)) ?? session.page(for: nil)
        SwiftUI.Group {
            if let stack = page.clientStack {
                ClientStackContent(node: stack).id(stack.viewID)
            } else if let root = page.root {
                NodeView(node: root).id(root.viewID)
            } else {
                SwiftUI.Color.clear
            }
        }
        .modifier(FrozenPage(isFrozen: page.isFrozen, isAroundStack: !page.innerStacks.isEmpty))
    }
}

/// The children of the outermost `<NavigationStack>` of a page. Its style applies to them, and not to other pages.
private struct ClientStackContent: View {
    let node: FyreNode

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?

    var body: some View {
        let modifiers = modifierParser?.parse(for: node).allAsViewModifiers ?? .empty
        node.childrenViews()
            .modifier(modifiers.keeping(node.stateToKeep))
            .disabled(node.isDisabled)
            .environment(node)
    }
}

/// Nothing on a page answers the user while another page covers it, or while the engine is on another one.
struct FrozenPage: ViewModifier {
    let isFrozen: Bool
    /// Whether the page is around a `NavigationStack`, whose back button still works.
    var isAroundStack = false

    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .environment(\.fyreIsFrozenSnapshot, isFrozen)
            .environment(\.fyreContext, fyreContext.withFrozenSnapshot(isFrozen))
            .environment(\.openURL, isFrozen ? OpenURLAction { _ in .discarded } : openURL)
            .allowsHitTesting(!isFrozen || isAroundStack)
    }
}

/// The page of a sheet or a full-screen cover. It has a stack of its own.
struct FyreNavigationModalContentView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry
    let isTop: Bool

    @Environment(\.fyreNamespace) private var fyreNamespace
    @AccessibilityFocusState private var modalAccessibilityFocus: FyreNodeID?

    var body: some View {
        let page = session.shownPage(at: entry)
        SwiftUI.Group {
            if let stack = page.clientStack {
                NodeView(node: stack).id(stack.viewID)
            } else if let root = page.root {
                if page.containers.isEmpty {
                    CoordinatedNavigationStack(
                        session: session, id: .client(above: entry.id), fyreNamespace: fyreNamespace
                    ) {
                        NodeView(node: root).id(root.viewID).withoutNavigationBar(true)
                    } page: { _ in
                        SwiftUI.EmptyView()
                    }
                } else {
                    NodeView(node: root).id(root.viewID)
                }
            } else {
                SwiftUI.Color.clear
            }
        }
        .modifier(FrozenPage(isFrozen: page.isFrozen, isAroundStack: !page.navigationStacks.isEmpty))
        .environment(\.fyreAccessibilityFocus, $modalAccessibilityFocus)
        .onAppear {
            session.noteModalMounted(entryID: entry.id)
            if isTop, let focusID = session.store.focusedNodeID {
                modalAccessibilityFocus = focusID
            }
        }
        .onChange(of: session.store.focusedNodeID) { _, newFocus in
            guard isTop, session.activeDialog == nil else { return }
            if modalAccessibilityFocus != newFocus {
                modalAccessibilityFocus = newFocus
            }
        }
        .onDisappear {
            session.noteModalUnmounted(entryID: entry.id)
        }
    }
}
