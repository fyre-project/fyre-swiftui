import SwiftUI
import FyreBridge

/// The stack that the client keeps around every page. A page does not have to contain one.
///
/// It is empty until the tab knows whether it is in a stack of the app.
struct ClientNavigationStack: View {
    let session: FyreTabSession

    /// Read here too: not even for a moment may there be a stack inside of the one of the app.
    @Environment(\.fyreIsInNavigationStack) private var isInNavigationStack

    var body: some View {
        if let isInStackOfApp = isInNavigationStack ?? session.isInStackOfApp {
            if isInStackOfApp { PageInStackOfApp(session: session) } else { layers }
        }
    }

    @ViewBuilder
    private var layers: some View {
        #if os(iOS)
        SwiftUI.ZStack {
            ForEach(session.layers) { view(of: $0) }
        }
        .animation(.default, value: session.layers.map(\.id))
        #else
        // Only iOS can keep a page that is behind another layer. macOS has one toolbar for all of them, and on the others the
        // page would shine through.
        if let layer = session.layers.last(where: { !$0.isEmpty }) { view(of: layer).id(layer.id) }
        #endif
    }

    @ViewBuilder
    private func view(of layer: FyreLayer) -> some View {
        switch layer.content {
        case .page(let entry): PageAloneView(session: session, entry: entry)
        case .stack(let path): StackLayerView(session: session, layer: layer, path: path)
        }
    }
}

/// Pages in a native stack.
private struct StackLayerView: View {
    let session: FyreTabSession
    let layer: FyreLayer
    let path: [NavigationCoordinator.StackEntry]

    @Environment(\.fyreNamespace) private var fyreNamespace

    var body: some View {
        if case .stack(let entryBelow) = layer.id {
            CoordinatedNavigationStack(session: session, id: .client(above: entryBelow), fyreNamespace: fyreNamespace) {
                if entryBelow == nil {
                    let entry = session.navigation.rootEntry
                    let page = entry.map(session.shownPage(at:)) ?? session.page(for: nil)
                    // Without a `<NavigationStack>`, the first page has no bar, as in SwiftUI.
                    ClientPageView(session: session, entry: entry).withoutNavigationBar(page.clientStack == nil)
                } else {
                    // Here the page below is visible.
                    SwiftUI.Color.clear.withClearBackground().withoutNavigationBar(true)
                }
            } page: { entry in
                ClientPageView(session: session, entry: entry)
            }
            .allowsHitTesting(!layer.isEmpty)
            .accessibilityHidden(layer.isEmpty)
        }
    }
}

/// A page that has stacks or columns of its own.
private struct PageAloneView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry?

    private var isFirst: Bool { entry == session.navigation.rootEntry }

    var body: some View {
        ClientPageView(session: session, entry: entry)
            .environment(\.fyreStackID, .client(above: entry?.id ?? ""))
            .environment(\.fyreIsOutsideOfStack, true)
            .environment(\.fyreEntryToLeave, isFirst ? nil : entry)
            #if os(iOS)
            .background(isFirst ? .clear : SwiftUI.Color(.systemBackground))
            .modifier(SwipeBack(session: session, entry: isFirst ? nil : entry))
            .transition(.move(edge: .trailing))
            #endif
    }
}

#if os(iOS)
/// Leaves a page with a swipe from the edge of the screen, as a native stack does.
private struct SwipeBack: ViewModifier {
    let session: FyreTabSession
    /// `nil` if there is nothing to go back to.
    let entry: NavigationCoordinator.StackEntry?

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var width: CGFloat = 0
    /// How far the finger has moved the page.
    @State private var distance: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .offset(x: layoutDirection == .rightToLeft ? -distance : distance)
            .simultaneousGesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { drag in
                        if canGoBack, startsAtEdge(drag) { distance = max(0, forward(drag.translation.width)) }
                    }
                    .onEnded { drag in
                        guard distance > 0, let entry else { return }
                        if forward(drag.predictedEndTranslation.width) > width / 2 {
                            session.goBack(from: entry)
                        } else {
                            withAnimation { distance = 0 }
                        }
                    }
            )
    }

    /// The stacks inside of the page come first.
    private var canGoBack: Bool {
        guard let entry, entry == session.navigation.topPlace else { return false }
        let page = session.shownPage(at: entry)
        guard let stack = page.stackInUse(lastUsed: nil, in: page.innerStacks) else { return true }
        return session.stackItems(in: .element(stack.viewID)).isEmpty
    }

    private func startsAtEdge(_ drag: DragGesture.Value) -> Bool {
        (layoutDirection == .rightToLeft ? width - drag.startLocation.x : drag.startLocation.x) < 24
    }

    private func forward(_ distance: CGFloat) -> CGFloat { layoutDirection == .rightToLeft ? -distance : distance }
}
#endif

extension EnvironmentValues {
    /// The page around a view, if that has to bring its own back button.
    @Entry var fyreEntryToLeave: NavigationCoordinator.StackEntry?
}

/// The back button of a page that no native stack has.
struct FyreBackButton: ToolbarContent {
    let entry: NavigationCoordinator.StackEntry?
    let session: FyreTabSession?

    var body: some ToolbarContent {
        if let entry, let session {
            SwiftUI.ToolbarItem(placement: placement) {
                SwiftUI.Button("Back", systemImage: "chevron.backward") { session.goBack(from: entry) }
            }
        }
    }

    private var placement: ToolbarItemPlacement {
        #if os(macOS)
        .navigation
        #else
        .topBarLeading
        #endif
    }
}

extension View {
    func withoutNavigationBar(_ isHidden: Bool) -> some View {
        #if os(macOS)
        self
        #else
        toolbarVisibility(isHidden ? .hidden : .automatic, for: .navigationBar)
        #endif
    }

    fileprivate func withClearBackground() -> some View {
        #if os(iOS)
        containerBackground(.clear, for: .navigation).navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }
}
