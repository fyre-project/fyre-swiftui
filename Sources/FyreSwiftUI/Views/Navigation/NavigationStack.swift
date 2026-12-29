//
//  NavigationStack.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// A `<NavigationStack>` further inside of a page, for example in a tab, or the one of a page on a sheet.
///
/// The outermost one of any other page is only a name for the stack that the client keeps around every page. So it shows its
/// children, and its style applies to this page.
struct NavigationStack: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreNearestStack) private var nearestStack
    @Environment(\.fyreClientStack) private var clientStack
    #if os(macOS)
    @Environment(\.fyreToolbarStack) private var toolbarStack
    #endif

    var body: some View {
        if node.viewID == clientStack || nearestStack?.isAround == true {
            // SwiftUI cannot show a stack inside of another one.
            SwiftUI.VStack { node.childrenViews() }
        } else if let session = session ?? fyreContext.session {
            CoordinatedNavigationStack(
                session: session, id: .element(node.viewID), fyreNamespace: fyreNamespace ?? fyreContext.namespace,
                stack: sharedStack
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

    private var sharedStack: NativeStack? {
        #if os(macOS)
        // A stack in a sidebar has no back button in the window toolbar, and one in a sheet or popover has a window of its own.
        node.isInPlace && !node.isInSidebar ? toolbarStack : nil
        #else
        nil
        #endif
    }
}

extension EnvironmentValues {
    /// The ``FyreNode/viewID`` of the outermost `<NavigationStack>` of a page.
    @Entry var fyreClientStack: FyreNodeID?
}

/// A native stack with the pages of the tab and the views that they have opened.
struct CoordinatedNavigationStack<Root: View, Page: View>: View {
    let session: FyreTabSession
    let id: FyreStackID
    let fyreNamespace: Namespace.ID?
    var stack: NativeStack?
    @ViewBuilder let root: Root
    @ViewBuilder let page: (NavigationCoordinator.StackEntry) -> Page

    private var items: Binding<[FyreStackItem]> {
        Binding(
            get: { session.stackItems(in: id) },
            set: { session.setStackItems($0, in: id) }
        )
    }

    var body: some View {
        FollowsTab(items, of: session, in: stack ?? NativeStack(), changesAtOnce: true) { items, stack in
            SwiftUI.NavigationStack(path: items) {
                inThisStack(root)
                    .modifier(FindsStack(stack: stack))
                    .navigationDestination(for: FyreStackItem.self) { item in
                        inThisStack(
                            SwiftUI.Group {
                                switch item {
                                case .page(let entry): page(entry)
                                case .view(let id): FyreOpenedViewContent(id: id, session: session)
                                }
                            }
                            .modifier(NotesDestination(session: session, item: item))
                            .modifier(HoldsItem(session: session, item: item, stackID: id))
                        )
                    }
            }
        }
    }

    private func inThisStack(_ content: some View) -> some View {
        content
            .correctsBar()
            .environment(\.fyreNearestStack, FyreNearestStack(id: id))
            .fyreSessionEnvironment(session, namespace: fyreNamespace)
    }
}

/// Tells the tab which pages and opened views SwiftUI shows.
struct NotesDestination: ViewModifier {
    let session: FyreTabSession
    let item: FyreStackItem

    func body(content: Content) -> some View {
        content
            .onAppear { session.noteDestinationMounted(entryID: item.mountKey) }
            .onDisappear { session.noteDestinationUnmounted(entryID: item.mountKey) }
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
        SwiftUI.VStack {
            if let stack = page?.innerStack(stackID) ?? node {
                stack.childrenViews()
            } else {
                NextScreenView(session: session, entry: shownEntry)
            }
        }
        .environment(\.fyreEntryToLeave, nil)
        .toolbar { FyreBackButton(entry: entry == nil ? entryToLeave : nil, session: session) }
        .modifier(FrozenPage(isFrozen: page?.isFrozen ?? isFrozenSnapshot))
        .modifier(ChangesInPlace(session: session))
        .modifier(RemembersOpening())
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
                SwiftUI.Color.clear.contentShape(.rect).onTapGesture { session.navigation.use(innerStack: stackID) }
            }
        }
    }
}

/// The page that belongs to an entry of the client's own stack.
struct ClientPageView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry?

    var body: some View {
        let page = session.shownPage(at: entry)
        SwiftUI.Group {
            if let root = page.root {
                NodeView(node: root).id(root.viewID)
            } else {
                NextScreenView(session: session, entry: entry)
            }
        }
        .environment(\.fyreClientStack, page.clientStack?.viewID)
        .modifier(FrozenPage(isFrozen: page.isFrozen, isAroundStack: !page.innerStacks().isEmpty))
        .modifier(ChangesInPlace(session: session))
        .modifier(RemembersOpening())
        #if os(macOS)
        .modifier(PageWindowTitle(title: (entry ?? session.navigation.rootEntry).map(session.navigation.current)?.title))
        #endif
    }
}

/// Shows a page that comes in place of another one at once, also where its elements have an animation.
struct ChangesInPlace: ViewModifier {
    let session: FyreTabSession?

    func body(content: Content) -> some View {
        content.transaction(value: session?.changesInPlace) {
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }
}

#if os(macOS)
/// The window shows the title of the page, unless something on it has a `navigationTitle`. SwiftUI takes the first title
/// that it finds, so this one comes after the page. The stack is for a page with several elements at its top.
private struct PageWindowTitle: ViewModifier {
    let title: String?

    func body(content: Content) -> some View {
        SwiftUI.VStack { content }
            .overlay {
                if let title, !title.isEmpty {
                    SwiftUI.Color.clear.frame(width: 0, height: 0).navigationTitle(title)
                }
            }
    }
}
#endif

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

/// The page of a sheet or a full-screen cover. Each `<NavigationStack>` in it is a stack of its own.
struct FyreNavigationModalContentView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry
    let isTop: Bool

    @AccessibilityFocusState private var modalAccessibilityFocus: FyreNodeID?
    #if os(macOS)
    @State private var toolbarStack = NativeStack(sharesToolbar: true)
    #endif

    var body: some View {
        let page = session.shownPage(at: entry)
        SwiftUI.Group {
            if let root = page.root {
                NodeView(node: root).id(root.viewID)
            } else {
                NextScreenView(session: session, entry: entry)
            }
        }
        #if os(macOS)
        .environment(\.fyreToolbarStack, toolbarStack)
        #endif
        .modifier(FrozenPage(isFrozen: page.isFrozen, isAroundStack: !page.innerStacks(isOnSheet: true).isEmpty))
        .modifier(ChangesInPlace(session: session))
        .modifier(RemembersOpening())
        .environment(\.fyreAccessibilityFocus, $modalAccessibilityFocus)
        .onAppear {
            session.noteModalMounted(entryID: entry.id)
            if isTop, let focusID = session.store.focusRequest?.voiceOverNodeID {
                modalAccessibilityFocus = focusID
            }
        }
        .onEveryChange(of: session.store.focusRequest) { _, request in
            guard isTop, session.activeDialog == nil, let request else { return }
            if modalAccessibilityFocus != request.voiceOverNodeID {
                modalAccessibilityFocus = request.voiceOverNodeID
            }
        }
        .onDisappear {
            session.noteModalUnmounted(entryID: entry.id)
        }
    }
}
