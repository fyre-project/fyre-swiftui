//
//  NavigationStack.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

extension EnvironmentValues {
    /// Indicates whether a view is hosted inside an engine-coordinated `NavigationStack`
    /// whose path is bound to `[NavigationCoordinator.StackEntry]`.
    @Entry var fyreInsideCoordinatedNavigationStack: Bool = false
}

/// Engine-coordinated SwiftUI `NavigationStack` driven by `session.navigation` (`NavigationCoordinator`).
///
/// - Pushes and pops reflect `session.navigation.path`.
/// - User swipe-back / Back taps shorten `session.navigation.path`, which calls `session.goBack()`.
/// - A page that another one covers keeps its views, but nobody can use it until the user comes back.
/// - Presents modal sheets and full-screen covers bound to `activeSheet` / `activeFullScreenCover`.
/// - Declarative `<NavigationLink>` children work seamlessly inside root and pushed views.
struct NavigationStack: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var resolvedNamespace: Namespace.ID? {
        fyreNamespace ?? fyreContext.namespace
    }

    private var stackID: String? {
        node.explicitID
    }

    var body: some View {
        if let activeSession {
            AttachedNavigationStackView(
                session: activeSession,
                navigation: activeSession.navigation,
                preferredStackID: stackID,
                fallbackNode: node,
                fyreNamespace: resolvedNamespace
            )
        } else {
            // Resilient fallback if rendered outside a FyreTabSession environment.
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

/// Hosts `SwiftUI.NavigationStack` with the pages of `NavigationCoordinator.path`, and the views that they have opened.
private struct AttachedNavigationStackView: View {
    let session: FyreTabSession
    let navigation: NavigationCoordinator
    let preferredStackID: String?
    let fallbackNode: FyreNode
    let fyreNamespace: Namespace.ID?

    var body: some View {
        let stackID = fallbackNode.viewID
        // Read here, so that SwiftUI follows it.
        let _ = session.stackItems(in: stackID)
        let items = Binding(
            get: { session.stackItems(in: stackID) },
            set: { session.setStackItems($0, in: stackID) }
        )
        SwiftUI.NavigationStack(path: items) {
            NavigationPageView(
                session: session,
                entry: navigation.rootEntry,
                preferredStackID: preferredStackID,
                enclosingNode: fallbackNode
            )
            .environment(\.fyreStackID, stackID)
            .fyreSessionEnvironment(session, namespace: fyreNamespace)
            .environment(\.fyreInsideCoordinatedNavigationStack, true)
            .navigationDestination(for: FyreStackItem.self) { item in
                SwiftUI.Group {
                    switch item {
                    case .page(let entry):
                        NavigationDestinationContentView(
                            entry: entry,
                            preferredStackID: preferredStackID,
                            fallbackNode: fallbackNode
                        )
                    case .view(let id):
                        FyreOpenedViewContent(id: id, session: session)
                    }
                }
                .environment(\.fyreStackID, stackID)
                .fyreSessionEnvironment(session, namespace: fyreNamespace)
                .environment(\.fyreInsideCoordinatedNavigationStack, true)
            }
        }
    }
}

/// The page of one history entry inside a `NavigationStack`.
///
/// Its structure does not depend on whether another page covers it. Otherwise SwiftUI would build its views again.
private struct NavigationPageView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry?
    let preferredStackID: String?
    /// The `<NavigationStack>` that this page is shown in. Its style is already on the stack itself.
    let enclosingNode: FyreNode

    var body: some View {
        let page = session.page(for: entry)
        SwiftUI.Group {
            if let root = page.root {
                if let stack = stack(of: page) {
                    NavigationStackChildren(node: stack, isEnclosing: stack === enclosingNode)
                } else {
                    NodeView(node: root).id(root.viewID)
                }
            } else {
                SwiftUI.Color.clear
            }
        }
        .modifier(FrozenPage(isFrozen: page.isFrozen))
    }

    /// The stack whose children the page shows. While a hidden stack goes away, it must not show what is in another one.
    private func stack(of page: FyreShownPage) -> FyreNode? {
        if enclosingNode.isInHiddenElement, enclosingNode.root === page.root { return enclosingNode }
        return page.navigationStacks.navigationStack(id: preferredStackID)
    }
}

/// The children of a `<NavigationStack>`. If the stack around them belongs to another page, they have its style, and that
/// of their `<body>`.
private struct NavigationStackChildren: View {
    let node: FyreNode
    let isEnclosing: Bool

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?

    var body: some View {
        let pageBody = isEnclosing ? nil : node.pageBody
        node.childrenViews()
            .modifier(modifiers(of: isEnclosing ? nil : node))
            .disabled(!isEnclosing && node.isDisabled)
            .environment(node)
            .modifier(modifiers(of: pageBody))
            .disabled(pageBody?.isDisabled == true)
            .modifier(PageLanguage(node: pageBody))
            .environment(node.pageBody)
    }

    private func modifiers(of element: FyreNode?) -> ModifierCollection {
        (element.flatMap { modifierParser?.parse(for: $0).allAsViewModifiers } ?? .empty).keeping(node.stateToKeep)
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

/// Renders an unwrapped `<NavigationStack>`'s children with its `style="..."` modifiers
/// and `.disabled(node.isDisabled)` applied cleanly without distributing styles across siblings
/// (used inside modals, where no outer `NodeView` wraps `node`).
private struct StyledNavigationStackContent: View {
    let node: FyreNode
    let session: FyreTabSession?
    let fyreContext: FyreRenderContext

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeParser: ModifierParser? {
        modifierParser ?? fyreContext.modifierParser ?? session?.engine.modifierParser
    }

    private var resolvedModifierCollection: ModifierCollection {
        guard node.hasEffectiveStyle else {
            return .empty
        }
        let parsed = activeParser?.parse(for: node)
            ?? ModifierParser.parseStatic(for: node)
        if parsed.hasIssues {
            FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: node, session: session)
        }
        return parsed.allAsViewModifiers
    }

    @ViewBuilder
    private var singleContainerContent: some View {
        let renderable = node.renderableNonTemplateChildren()
        if renderable.count == 1 {
            NodeView(node: renderable[0]).id(renderable[0].viewID)
        } else if renderable.isEmpty {
            SwiftUI.EmptyView()
        } else {
            SwiftUI.VStack(spacing: 0) {
                ForEach(FyreNode.disambiguatedChildren(renderable)) { item in
                    NodeView(node: item.node)
                }
            }
        }
    }

    var body: some View {
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        let boundContext: FyreRenderContext = if fyreContext.isAttached {
            fyreContext.withNode(node).withFrozenSnapshot(frozen)
        } else {
            FyreRenderContext(
                session: session,
                node: node,
                namespace: fyreContext.namespace,
                isFrozenSnapshot: frozen
            )
        }

        singleContainerContent
            .modifier(resolvedModifierCollection.keeping(node.stateToKeep))
            .disabled(node.isDisabled)
            .environment(node)
            .environment(\.fyreContext, boundContext)
    }
}

private struct NavigationDestinationContentView: View {
    let entry: NavigationCoordinator.StackEntry
    let preferredStackID: String?
    let fallbackNode: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var resolvedNamespace: Namespace.ID? {
        fyreNamespace ?? fyreContext.namespace
    }

    var body: some View {
        if let activeSession {
            // Read observable navigation & mount-state properties synchronously so SwiftUI tracks updates.
            let _ = activeSession.navigation.path
            let _ = activeSession.navigation.activeSheet
            let _ = activeSession.navigation.activeFullScreenCover
            let isMounted = activeSession.isDestinationMounted(entry.id)
            let isTopDestination = activeSession.navigation.path.last?.id == entry.id
            // Gate modal ownership strictly on `isDestinationMounted(entry.id)` so ownership
            // with `FyreSessionModalHost` (`!session.hasMountedDestination`) is mutually exclusive.
            let ownsModals = isMounted && isTopDestination

            let sheetBinding = Binding<NavigationCoordinator.StackEntry?>(
                get: { ownsModals ? activeSession.navigation.activeSheet : nil },
                set: { newValue in
                    if activeSession.isDestinationMounted(entry.id),
                       activeSession.navigation.path.last?.id == entry.id
                    {
                        activeSession.navigation.activeSheet = newValue
                    }
                }
            )

            // Present fullScreenCover / macOS cover sheet on the outer destination ONLY when
            // no sheet is active; when a sheet IS active, nest the cover inside the sheet content
            // so SwiftUI/UIKit never drops simultaneous sibling modal presentations.
            let outerCoverBinding = Binding<NavigationCoordinator.StackEntry?>(
                get: {
                    (ownsModals && activeSession.navigation.activeSheet == nil)
                        ? activeSession.navigation.activeFullScreenCover
                        : nil
                },
                set: { newValue in
                    if activeSession.isDestinationMounted(entry.id),
                       activeSession.navigation.path.last?.id == entry.id,
                       activeSession.navigation.activeSheet == nil
                    {
                        activeSession.navigation.activeFullScreenCover = newValue
                    }
                }
            )

            let nestedCoverBinding = Binding<NavigationCoordinator.StackEntry?>(
                get: {
                    (ownsModals && activeSession.navigation.activeSheet != nil)
                        ? activeSession.navigation.activeFullScreenCover
                        : nil
                },
                set: { newValue in
                    if activeSession.isDestinationMounted(entry.id),
                       activeSession.navigation.path.last?.id == entry.id,
                       activeSession.navigation.activeSheet != nil
                    {
                        activeSession.navigation.activeFullScreenCover = newValue
                    }
                }
            )

            let destinationContent = NavigationPageView(
                session: activeSession,
                entry: entry,
                preferredStackID: preferredStackID,
                enclosingNode: fallbackNode
            )

            #if os(macOS)
            destinationContent
                .onAppear {
                    activeSession.noteDestinationMounted(entryID: entry.id)
                }
                .onDisappear {
                    activeSession.noteDestinationUnmounted(entryID: entry.id)
                }
                .sheet(item: sheetBinding, onDismiss: activeSession.removeClosedDialogHosts) { modalEntry in
                    FyreNavigationModalContentView(
                        entry: modalEntry,
                        isTop: activeSession.navigation.activeFullScreenCover == nil
                    )
                    .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                    .environment(\.fyreInsideCoordinatedNavigationStack, false)
                    .environment(\.fyreZOrder, 1_800_000_000)
                    .modifier(FyreDialogPresenter(session: activeSession, isOpen: { sheetBinding.wrappedValue != nil }))
                    .sheet(item: nestedCoverBinding, onDismiss: activeSession.removeClosedDialogHosts) { coverEntry in
                        FyreNavigationModalContentView(entry: coverEntry, isTop: true)
                            .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                            .environment(\.fyreInsideCoordinatedNavigationStack, false)
                            .environment(\.fyreZOrder, 1_950_000_000)
                            .modifier(FyreDialogPresenter(session: activeSession, isOpen: { nestedCoverBinding.wrappedValue != nil }))
                    }
                }
                .background(
                    SwiftUI.Color.clear
                        .sheet(item: outerCoverBinding, onDismiss: activeSession.removeClosedDialogHosts) { coverEntry in
                            FyreNavigationModalContentView(entry: coverEntry, isTop: true)
                                .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                                .environment(\.fyreInsideCoordinatedNavigationStack, false)
                                .environment(\.fyreZOrder, 1_800_000_000)
                                .modifier(FyreDialogPresenter(session: activeSession, isOpen: { outerCoverBinding.wrappedValue != nil }))
                        }
                )
            #else
            destinationContent
                .onAppear {
                    activeSession.noteDestinationMounted(entryID: entry.id)
                }
                .onDisappear {
                    activeSession.noteDestinationUnmounted(entryID: entry.id)
                }
                .sheet(item: sheetBinding, onDismiss: activeSession.removeClosedDialogHosts) { modalEntry in
                    FyreNavigationModalContentView(
                        entry: modalEntry,
                        isTop: activeSession.navigation.activeFullScreenCover == nil
                    )
                    .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                    .environment(\.fyreInsideCoordinatedNavigationStack, false)
                    .environment(\.fyreZOrder, 1_800_000_000)
                    .modifier(FyreDialogPresenter(session: activeSession, isOpen: { sheetBinding.wrappedValue != nil }))
                    .fullScreenCover(item: nestedCoverBinding, onDismiss: activeSession.removeClosedDialogHosts) { coverEntry in
                        FyreNavigationModalContentView(entry: coverEntry, isTop: true)
                            .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                            .environment(\.fyreInsideCoordinatedNavigationStack, false)
                            .environment(\.fyreZOrder, 1_950_000_000)
                            .modifier(FyreDialogPresenter(session: activeSession, isOpen: { nestedCoverBinding.wrappedValue != nil }))
                    }
                }
                .fullScreenCover(item: outerCoverBinding, onDismiss: activeSession.removeClosedDialogHosts) { coverEntry in
                    FyreNavigationModalContentView(entry: coverEntry, isTop: true)
                        .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                        .environment(\.fyreInsideCoordinatedNavigationStack, false)
                        .environment(\.fyreZOrder, 1_800_000_000)
                        .modifier(FyreDialogPresenter(session: activeSession, isOpen: { outerCoverBinding.wrappedValue != nil }))
                }
            #endif
        } else {
            fallbackNode.childrenViews()
        }
    }
}

/// Renders the page of a modal sheet or full-screen cover.
///
/// When the modal document contains a `<NavigationStack>`, wraps its children in an isolated
/// unbound `SwiftUI.NavigationStack` so modal `navigationTitle` and toolbar items render properly
/// without binding to the root coordinator's `path`.
struct FyreNavigationModalContentView: View {
    let entry: NavigationCoordinator.StackEntry
    let isTop: Bool

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace

    @AccessibilityFocusState private var modalAccessibilityFocus: FyreNodeID?

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var resolvedNamespace: Namespace.ID? {
        fyreNamespace ?? fyreContext.namespace
    }

    var body: some View {
        SwiftUI.Group {
            if let activeSession {
                let page = activeSession.page(for: entry)
                SwiftUI.Group {
                    if let stackNode = page.navigationStacks.first {
                        SwiftUI.NavigationStack {
                            StyledNavigationStackContent(
                                node: stackNode,
                                session: activeSession,
                                fyreContext: fyreContext.withFrozenSnapshot(page.isFrozen)
                            )
                        }
                        .fyreSessionEnvironment(activeSession, namespace: resolvedNamespace)
                        .modifier(PageBodyModifier(node: stackNode.pageBody))
                    } else if let root = page.root {
                        NodeView(node: root).id(root.viewID)
                    } else {
                        SwiftUI.Color.clear
                    }
                }
                .environment(\.fyreAccessibilityFocus, $modalAccessibilityFocus)
                .environment(\.fyreInsideCoordinatedNavigationStack, false)
                .modifier(FrozenPage(isFrozen: page.isFrozen))
            } else {
                SwiftUI.Color.clear
            }
        }
        .onAppear {
            activeSession?.noteModalMounted(entryID: entry.id)
            if isTop, let focusID = activeSession?.store.focusedNodeID {
                modalAccessibilityFocus = focusID
            }
        }
        .onChange(of: activeSession?.store.focusedNodeID) { _, newFocus in
            guard isTop, activeSession?.activeDialog == nil else { return }
            if modalAccessibilityFocus != newFocus {
                modalAccessibilityFocus = newFocus
            }
        }
        .onDisappear {
            activeSession?.noteModalUnmounted(entryID: entry.id)
        }
    }
}
