import SwiftUI
import FyreBridge

/// The stack that the client keeps around every page. A page does not have to contain one.
struct ClientNavigationStack: View {
    let session: FyreTabSession

    /// How far a page has to move to be next to the screen.
    @State private var width: CGFloat = 0

    var body: some View {
        let pages = session.pages
        #if os(iOS)
        let layers = session.layers
        let layerInFront = session.layerInFront
        SwiftUI.ZStack {
            ForEach(layers, id: \.self) { layer in
                // Without this, a stack without pages would take the touches for the page that is visible in it.
                let isInUse = layer == layerInFront
                view(of: layer, with: pages)
                    .allowsHitTesting(isInUse)
                    // `accessibilityHidden(false)` would show elements that the page hides.
                    .accessibilityHidden(true, isEnabled: !isInUse)
                    .transition(layer.position == 0 ? .identity : .modifier(
                        active: Moved(animatableData: 1, width: width), identity: Moved(animatableData: 0, width: width)
                    ))
            }
        }
        .animation(.default, value: layers)
        .onEveryGeometryChange(for: CGFloat.self) {
            $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing
        } action: {
            width = $0
        }
        .onEveryChange(of: layerInFront) {
            // SwiftUI leaves the keyboard open for a field that is behind another layer.
            (KeyboardFocus.textInput(in: session) as? UIResponder)?.resignFirstResponder()
        }
        #elseif os(tvOS)
        LayerAfterSlide(session: session) { view(of: $0, with: pages) }
        #else
        // Only iOS can keep a page that is behind another layer. macOS has one toolbar for all of them, and on the others the
        // page would shine through.
        SwiftUI.Group {
            if let layer = session.layerInFront { view(of: layer, with: pages).id(layer) }
        }
        #if os(macOS)
        // A new stack brings its back button a moment later. If the toolbar was empty until then, SwiftUI would replace it, and the
        // window would change its size. Nobody sees a spacer.
        .toolbar { if hasBackButton { SwiftUI.ToolbarSpacer(.fixed) } }
        #endif
        #endif
    }

    #if os(macOS)
    /// Whether the layer in front leads back to another page.
    private var hasBackButton: Bool {
        guard let layer = session.layerInFront else { return false }
        return layer.position > 0 || !session.stackItems(in: .client(from: 0)).isEmpty
    }
    #endif

    @ViewBuilder
    private func view(of layer: FyreLayer, with pages: [NavigationCoordinator.StackEntry?]) -> some View {
        switch layer {
        case .page(let position):
            PageAloneView(session: session, entry: pages[position], position: position, width: width)
        case .stack(let start):
            PagesInStackView(session: session, start: start)
        }
    }
}

#if os(tvOS)
/// Shows the layer in front. If something still slides in the last one, that comes to its end first, which takes some milliseconds.
///
/// UIKit locks the focus of a stack during a slide. If the stack goes away in the middle of that, the lock stays, and nothing has the focus until
/// the user presses a button.
private struct LayerAfterSlide<Content: View>: View {
    let session: FyreTabSession
    @ViewBuilder let content: (FyreLayer) -> Content

    /// The one that has been in front until now.
    @State private var last: FyreLayer?

    var body: some View {
        let layer = session.layerInFront
        let isLate = last.map { $0 != layer && session.layers.contains($0) } == true && slidingStack != nil
        SwiftUI.ZStack {
            if let shown = isLate ? last : layer { content(shown).id(shown) }
        }
        .task(every: layer) {
            if isLate, let stack = slidingStack {
                // The stack goes anyway, so nobody misses the rest of the slide.
                stack.view.layer.speed = 1_000
                let end = ContinuousClock.now + .seconds(1)
                while stack.transitionCoordinator != nil, ContinuousClock.now < end, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(1))
                }
            }
            if !Task.isCancelled { last = layer }
        }
    }

    private var slidingStack: UINavigationController? {
        func find(in controller: UIViewController) -> UINavigationController? {
            if let stack = controller as? UINavigationController, stack.transitionCoordinator != nil { return stack }
            return controller.children.lazy.compactMap(find).first
        }
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return window?.rootViewController.flatMap(find)
    }
}
#endif

/// Pages in a native stack.
private struct PagesInStackView: View {
    let session: FyreTabSession
    /// The position of the first of them.
    let start: Int

    @Environment(\.fyreNamespace) private var fyreNamespace

    var body: some View {
        CoordinatedNavigationStack(session: session, id: .client(from: start), fyreNamespace: fyreNamespace) {
            if start == 0 {
                let entry = session.navigation.rootEntry
                // Without a `<NavigationStack>`, the first page has no bar, as in SwiftUI.
                ClientPageView(session: session, entry: entry)
                    .withoutNavigationBar(session.shownPage(at: entry).kind != .stack)
            } else {
                // Here the page below is visible.
                SwiftUI.Color.clear.withClearBackground().withoutNavigationBar(true)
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
    /// How far a swipe can move it.
    let width: CGFloat
    #if os(macOS)
    @State private var toolbarStack = NativeStack(sharesToolbar: true)
    #endif

    var body: some View {
        let entryToLeave = position == 0 ? nil : entry
        ClientPageView(session: session, entry: entry)
            .environment(\.fyreNearestStack, FyreNearestStack(id: .client(from: position + 1), isAround: false))
            #if os(macOS)
            .environment(\.fyreToolbarStack, toolbarStack)
            #endif
            #if os(tvOS)
            // The back button is on the remote. Without this, it closes the app.
            .onExitCommand(perform: session.canGoBack(from: entryToLeave) ? { entryToLeave.map(session.goBack) } : nil)
            #else
            .environment(\.fyreEntryToLeave, entryToLeave)
            #endif
            #if os(iOS)
            .background(position == 0 ? .clear : SwiftUI.Color(.systemBackground))
            .modifier(SwipeBack(session: session, entry: entryToLeave, width: width))
            #endif
    }
}

#if os(iOS)
/// Moves a page to the side.
private struct Moved: ViewModifier, Animatable {
    /// From 0, where the page is in its place, to 1, where it is next to the screen.
    var animatableData: CGFloat
    let width: CGFloat

    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        // On iOS 27.0, the bar of a page that is next to the screen when it is new never gets its margins. So the page is still
        // in its place then, where nobody sees it.
        let part = animatableData < 1 ? animatableData : 0
        content
            .transformEffect(CGAffineTransform(translationX: (layoutDirection == .rightToLeft ? -part : part) * width, y: 0))
            .opacity(animatableData < 1 ? 1 : 0)
    }
}

/// Leaves a page with a swipe from the edge of the screen, as a native stack does.
private struct SwipeBack: ViewModifier {
    let session: FyreTabSession
    /// `nil` if there is nothing to go back to.
    let entry: NavigationCoordinator.StackEntry?
    let width: CGFloat

    @Environment(\.layoutDirection) private var layoutDirection
    /// How far the finger has moved the page, as a part of the width.
    @State private var part: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .modifier(Moved(animatableData: part, width: width))
            .gesture(EdgeSwipe(
                edge: layoutDirection == .rightToLeft ? .right : .left, isEnabled: session.canGoBack(from: entry)
            ) { swipe in
                let moved = abs(swipe.translation(in: swipe.view).x)
                switch swipe.state {
                case .began, .changed:
                    part = moved / width
                default:
                    if swipe.state == .ended, let entry, moved + abs(swipe.velocity(in: swipe.view).x) / 4 > width / 2 {
                        session.goBack(from: entry)
                    }
                    withAnimation { part = 0 }
                }
            })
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
            SwiftUI.ToolbarItem(placement: Self.placement) {
                SwiftUI.Button(String(.ofClient("Back"), in: session.appLocale), systemImage: "chevron.backward") {
                    session.goBack(from: entry)
                }
            }
        }
    }

    static var placement: ToolbarItemPlacement {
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
