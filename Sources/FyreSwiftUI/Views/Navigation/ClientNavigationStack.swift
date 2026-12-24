import SwiftUI
import FyreBridge

/// The stack that the client keeps around every page. A page does not have to contain one.
struct ClientNavigationStack: View {
    let session: FyreTabSession

    /// Whether the user is swiping back, and already sees what is behind the layer in front.
    @State private var isGoingBack = false
    /// How far a page has to move to be next to the screen.
    @State private var width: CGFloat = 0

    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let pages = session.pages
        #if os(iOS)
        let layers = session.layers
        let layerInFront = session.layerInFront
        SwiftUI.ZStack {
            ForEach(layers, id: \.self) { layer in
                let isBehind = layer.position < layerInFront?.position ?? 0
                let isCovered = isBehind && !isGoingBack
                view(of: layer, with: pages)
                    .allowsHitTesting(!isBehind)
                    // So VoiceOver finds nothing in it, but it stays until the layer in front has come in. What is in a native
                    // stack does not follow `accessibilityHidden`.
                    .animation(isCovered ? .linear(duration: 0.01).delay(1) : nil) { $0.opacity(isCovered ? 0 : 1) }
                    .transition(layer.position == 0 ? .identity : .modifier(
                        active: Moved(distance: layoutDirection == .rightToLeft ? -width : width), identity: Moved(distance: 0)
                    ))
            }
        }
        .animation(.default, value: layers)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing
        } action: {
            width = $0
        }
        .onChange(of: layerInFront) {
            isGoingBack = false
            // SwiftUI leaves the keyboard open for a field that is behind another layer.
            (KeyboardFocus.textInput(in: session) as? UIResponder)?.resignFirstResponder()
        }
        #else
        // Only iOS can keep a page that is behind another layer. macOS has one toolbar for all of them, and on the others the
        // page would shine through.
        if let layer = session.layerInFront { view(of: layer, with: pages).id(layer) }
        #endif
    }

    @ViewBuilder
    private func view(of layer: FyreLayer, with pages: [NavigationCoordinator.StackEntry?]) -> some View {
        switch layer {
        case .page(let position):
            PageAloneView(session: session, entry: pages[position], position: position, isGoingBack: $isGoingBack)
        case .stack(let start):
            PagesInStackView(session: session, start: start, isGoingBack: $isGoingBack)
        }
    }
}

/// Pages in a native stack.
private struct PagesInStackView: View {
    let session: FyreTabSession
    /// The position of the first of them.
    let start: Int
    @Binding var isGoingBack: Bool

    @Environment(\.fyreNamespace) private var fyreNamespace

    var body: some View {
        CoordinatedNavigationStack(session: session, id: .client(from: start), fyreNamespace: fyreNamespace) {
            if start == 0 {
                let entry = session.navigation.rootEntry
                // Without a `<NavigationStack>`, the first page has no bar, as in SwiftUI.
                ClientPageView(session: session, entry: entry)
                    .withoutNavigationBar(session.shownPage(at: entry).clientStack == nil)
            } else {
                // Here the page below is visible.
                SwiftUI.Color.clear.withClearBackground().withoutNavigationBar(true)
                    .onAppear { isGoingBack = !session.stackItems(in: .client(from: start)).isEmpty }
                    .onDisappear { isGoingBack = false }
            }
        } page: { entry in
            ClientPageView(session: session, entry: entry)
        }
    }
}

/// A page that has stacks or columns of its own.
private struct PageAloneView: View {
    let session: FyreTabSession
    /// It is still this one while it goes away.
    let entry: NavigationCoordinator.StackEntry?
    let position: Int
    @Binding var isGoingBack: Bool

    var body: some View {
        let entryToLeave = position == 0 ? nil : entry
        ClientPageView(session: session, entry: entry)
            .environment(\.fyreNearestStack, FyreNearestStack(id: .client(from: position + 1), isAround: false))
            #if os(tvOS)
            // The back button is on the remote. Without this, it closes the app. The stacks inside of the page come first.
            .onExitCommand(perform: entryToLeave.map { entry in { session.goBack(from: entry) } })
            #else
            .environment(\.fyreEntryToLeave, entryToLeave)
            #endif
            #if os(iOS)
            .background(position == 0 ? .clear : SwiftUI.Color(.systemBackground))
            .modifier(SwipeBack(session: session, entry: entryToLeave, isGoingBack: $isGoingBack))
            #endif
    }
}

#if os(iOS)
/// Moves a page sideways. SwiftUI's own `offset` and `move` also tell UIKit where the page is, and next to the screen its bar
/// gets no margins.
private struct Moved: ViewModifier {
    let distance: CGFloat

    func body(content: Content) -> some View {
        content.transformEffect(CGAffineTransform(translationX: distance, y: 0))
    }
}

/// Leaves a page with a swipe from the edge of the screen, as a native stack does.
private struct SwipeBack: ViewModifier {
    let session: FyreTabSession
    /// `nil` if there is nothing to go back to.
    let entry: NavigationCoordinator.StackEntry?
    @Binding var isGoingBack: Bool

    @Environment(\.layoutDirection) private var layoutDirection
    /// How far the finger has moved the page.
    @State private var distance: CGFloat = 0

    func body(content: Content) -> some View {
        let isRightToLeft = layoutDirection == .rightToLeft
        content
            .modifier(Moved(distance: isRightToLeft ? -distance : distance))
            .gesture(EdgeSwipe(edge: isRightToLeft ? .right : .left, isEnabled: canGoBack) { swipe in
                let width = swipe.view?.bounds.width ?? 0
                let moved = abs(swipe.translation(in: swipe.view).x)
                switch swipe.state {
                case .began, .changed:
                    isGoingBack = true
                    distance = moved
                case .ended where moved + abs(swipe.velocity(in: swipe.view).x) / 4 > width / 2:
                    if let entry { session.goBack(from: entry) }
                default:
                    isGoingBack = false
                    withAnimation { distance = 0 }
                }
            })
    }

    /// The stacks inside of the page come first.
    private var canGoBack: Bool {
        guard let entry, entry == session.navigation.topPlace else { return false }
        let page = session.shownPage(at: entry)
        guard let stack = page.stackInUse(lastUsed: nil, in: page.innerStacks()) else { return true }
        return session.stackItems(in: .element(stack.viewID)).isEmpty
    }
}

private struct EdgeSwipe: UIGestureRecognizerRepresentable {
    let edge: UIRectEdge
    let isEnabled: Bool
    let onChange: (UIScreenEdgePanGestureRecognizer) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer { UIScreenEdgePanGestureRecognizer() }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.edges = edge
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        onChange(recognizer)
    }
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
    fileprivate func withoutNavigationBar(_ isHidden: Bool) -> some View {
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
