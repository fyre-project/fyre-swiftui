import SwiftUI
import FyreBridge

/// Where an app shows a `FyreView`.
///
/// SwiftUI cannot show a stack inside of another one. So in a stack of the app, all pages go into that one, and there is
/// only one bar. A page that opens there covers the whole `FyreView`, with the dialogs, the banners and all else that this
/// has around its page. So every page is in a `FyreView` of its own.
enum PlaceInApp {
    /// In a window, on a sheet or in a tab. The view has a stack inside.
    case outside
    /// In a stack of the app. The app has its path, so each page opens the next one.
    case stack
    /// In a column of a split view. SwiftUI only opens pages there if there is a stack, so the view brings one around itself.
    case column
}

/// Finds out where the app shows a `FyreView`, and opens the pages after the first one if they are in a `FyreView` of their
/// own.
struct StackOfApp<Content: View>: View {
    let session: FyreTabSession?
    /// The page or the opened view that the `FyreView` shows. `nil` stands for the first page.
    let item: FyreStackItem?
    let nextView: (FyreStackItem, FyreTabSession) -> FyreView
    @ViewBuilder let content: (PlaceInApp) -> Content

    /// Where the first page is.
    @State private var place: PlaceInApp?
    @State private var canOpenPages = false
    @State private var browser = BrowserOfApp()
    @Environment(\.fyreStackBelow) private var stackBelow

    var body: some View {
        let place = item == nil ? place : session?.placeInApp
        switch place {
        case .outside:
            content(.outside)
        case .stack:
            FollowsTab(nextItem, of: session, in: NativeStack(above: stackBelow)) { next, stack in
                content(.stack).correctsBar().modifier(FindsBrowser(browser: browser)).modifier(FindsStack(stack: stack))
                    .navigationDestination(item: next) { destination($0).environment(\.fyreStackBelow, stack) }
            }
        case .column where item == nil:
            // Not with `navigationDestination(item:)`: a stack that is not there from the start loses the first page of that.
            FollowsTab(items, of: session, changesAtOnce: true) { items, stack in
                SwiftUI.NavigationStack(path: items) {
                    content(.column).correctsBar().modifier(FindsBrowser(browser: browser)).modifier(FindsStack(stack: stack))
                        .navigationDestination(for: FyreStackItem.self, destination: destination)
                }
            }
            .modifier(ChangesInPlace(session: session))
        case .column:
            content(.column).correctsBar()
        case nil where canOpenPages:
            #if os(watchOS)
            SwiftUI.Color.clear.onAppear { self.place = .stack }
            #else
            ColumnFinder { self.place = $0 ? .column : .stack }
            #endif
        case nil:
            SwiftUI.Color.clear.background {
                // Outside of stacks and split views, SwiftUI disables such a link.
                SwiftUI.NavigationLink(value: 0) {
                    LinkReader { isEnabled in
                        if isEnabled { canOpenPages = true } else { self.place = .outside }
                    }
                }
                .environment(\.isEnabled, true)
                .hidden()
            }
        }
    }

    private var nextItem: Binding<FyreStackItem?> {
        Binding(
            get: { session?.item(after: item) },
            set: { if $0 == nil { session?.goBack(to: item) } }
        )
    }

    private var items: Binding<[FyreStackItem]> {
        Binding(
            get: { session?.stackItems(in: .app) ?? [] },
            set: { session?.setStackItems($0, in: .app) }
        )
    }

    @ViewBuilder
    private func destination(_ next: FyreStackItem) -> some View {
        if let session {
            // Without `AnyView`, the type of a `FyreView` would contain itself.
            AnyView(nextView(next, session))
                .environment(\.openURL, browser.action)
                .modifier(NotesDestination(session: session, item: next))
                .modifier(HoldsItem(session: session, item: next, stackID: .app))
                .id(next)
        }
    }
}

/// Opens websites the way that the app has set around its `FyreView`. SwiftUI gives a page only what is around the stack.
@MainActor
private final class BrowserOfApp {
    var openURL: OpenURLAction?

    var action: OpenURLAction {
        OpenURLAction { url in
            self.openURL?(url)
            return .handled
        }
    }
}

/// Finds out how the app opens websites.
///
/// For SwiftUI, `openURL` is another one with every update around it. If ``StackOfApp`` read it, it would hand over new pages each
/// time. Where a stack then updates everything around a new page, that would never end, and AppKit ends the app.
private struct FindsBrowser: ViewModifier {
    let browser: BrowserOfApp

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let _ = browser.openURL = openURL
        // The content has this action already. But SwiftUI never runs the body of a modifier that only returns its content.
        content.environment(\.openURL, openURL)
    }
}

private struct LinkReader: View {
    let report: (_ isEnabled: Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        SwiftUI.Color.clear.onAppear { report(isEnabled) }
    }
}

#if os(macOS)
/// Says whether it is on the first page of a column. SwiftUI lets nobody know that, but the window does.
private struct ColumnFinder: NSViewRepresentable {
    let report: @MainActor (_ isFirstInColumn: Bool) -> Void

    @Environment(\.isPresented) private var isPresented

    final class FinderView: NSView {
        var report: (@MainActor (Bool) -> Void)?
        var isPresented = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            let isInColumn = sequence(first: self as NSView, next: \.superview).contains { $0 is NSSplitView }
            guard isInColumn, isPresented else {
                report?(isInColumn)
                return
            }
            // A page further up in a stack counts as presented, but sometimes the first one does, too. It has no back button.
            // SwiftUI adds that after this.
            Task {
                report?(window?.toolbar?.items.contains { $0.itemIdentifier.rawValue.hasSuffix("navigationStack.back") } != true)
            }
        }
    }

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.report = report
        view.isPresented = isPresented
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {}
}
#elseif os(watchOS)
#else
/// Says whether it is on the first page of a column. SwiftUI lets nobody know that, but its controllers do.
private struct ColumnFinder: UIViewRepresentable {
    let report: @MainActor (_ isFirstInColumn: Bool) -> Void

    @Environment(\.isPresented) private var isPresented

    final class FinderView: UIView {
        var report: (@MainActor (Bool) -> Void)?
        var isPresented = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            let controllers = sequence(first: self as UIResponder, next: \.next).compactMap { $0 as? UIViewController }
            guard let stack = controllers.lazy.compactMap({ $0 as? UINavigationController }).first else {
                // An Apple TV has none in a split view. There, only a page further up in a stack counts as presented.
                report?(!isPresented)
                return
            }
            guard let columns = controllers.lazy.compactMap({ $0 as? UISplitViewController }).first,
                  let position = stack.viewControllers.firstIndex(where: controllers.contains) else {
                report?(false)
                return
            }
            // An iPhone shows all columns in one stack. The columns whose pages it has taken over have none left.
            let empty = [UISplitViewController.Column.primary, .supplementary, .secondary].filter {
                (columns.viewController(for: $0) as? UINavigationController)?.viewControllers.isEmpty == true
            }
            report?(position < max(1, empty.count))
        }
    }

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.report = report
        view.isPresented = isPresented
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {}
}
#endif

extension FyreTabSession {
    /// What the `FyreView` in front shows in a stack of the app. `nil` stands for the first page.
    var itemInFront: FyreStackItem? { placeInApp == .outside ? nil : stackItems(in: .app).last }

    /// Whether the `FyreView` with this item shows the sheets and covers. That is the one in front, as soon as SwiftUI has shown it.
    func showsModals(_ item: FyreStackItem?) -> Bool {
        item == itemInFront && (item == nil || item.map { isDestinationMounted($0.mountKey) } == true)
    }

    func item(after item: FyreStackItem?) -> FyreStackItem? {
        let items = stackItems(in: .app)
        guard let item else { return items.first }
        return items.firstIndex(of: item).flatMap { items.dropFirst($0 + 1).first }
    }

    /// The user has left everything in front of `item`.
    func goBack(to item: FyreStackItem?) {
        guard let next = self.item(after: item) else { return }
        setStackItems(Array(stackItems(in: .app).prefix { $0 != next }), in: .app)
    }
}

/// What a `FyreView` shows in a stack of the app.
struct PageInStackOfApp: View {
    let session: FyreTabSession
    /// `nil` stands for the first page.
    let item: FyreStackItem?

    var body: some View {
        SwiftUI.Group {
            switch item {
            case .page(let entry): ClientPageView(session: session, entry: entry)
            case .view(let id): FyreOpenedViewContent(id: id, session: session)
            case nil: ClientPageView(session: session, entry: session.navigation.rootEntry)
            }
        }
        .environment(\.fyreNearestStack, FyreNearestStack(id: .app))
    }
}
