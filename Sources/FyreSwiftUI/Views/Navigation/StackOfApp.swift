import SwiftUI
import FyreBridge

extension EnvironmentValues {
    /// Whether the app shows a `FyreView` in a `NavigationStack` that is in a split view.
    ///
    /// `FyreView` finds out by itself whether the app has a stack around it, and all pages go into that one. Only in a split
    /// view it cannot tell a column with a stack from one without, and brings a stack of its own. So there the app has to say
    /// it: `FyreView(url: url, engine: engine).environment(\.fyreIsInNavigationStack, true)`.
    @Entry public var fyreIsInNavigationStack = false
}

/// Finds out whether the app shows a `FyreView` in a `NavigationStack` of its own.
///
/// SwiftUI cannot show a stack inside of another one. So there, all pages go into the stack of the app, and there is only
/// one bar. In a column of a split view, SwiftUI only shows other pages if there is a stack. So the view brings one.
struct StackOfApp<Content: View>: View {
    @ViewBuilder let content: (_ isInStackOfApp: Bool) -> Content

    private enum Place { case outside, stack, column }

    @Environment(\.fyreIsInNavigationStack) private var isInNavigationStack
    @State private var place: Place?
    @State private var canPush = false

    var body: some View {
        switch isInNavigationStack ? .stack : place {
        case .outside:
            content(false)
        case .stack:
            content(true)
        case .column:
            SwiftUI.NavigationStack { content(true) }
        case nil where canPush:
            #if os(watchOS)
            SwiftUI.Color.clear.onAppear { place = .stack }
            #else
            SplitViewFinder { place = $0 ? .column : .stack }
            #endif
        case nil:
            // Outside of stacks and split views, SwiftUI disables such a link.
            SwiftUI.NavigationLink(value: 0) {
                LinkReader { isEnabled in
                    if isEnabled { canPush = true } else { place = .outside }
                }
            }
            .environment(\.isEnabled, true)
            .hidden()
        }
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
/// Says whether there is a split view around it.
private struct SplitViewFinder: NSViewRepresentable {
    let report: @MainActor (Bool) -> Void

    final class FinderView: NSView {
        var report: (@MainActor (Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            report?(sequence(first: self as NSView, next: \.superview).contains { $0 is NSSplitView })
        }
    }

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.report = report
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {}
}
#elseif !os(watchOS)
/// Says whether there is a split view around it.
private struct SplitViewFinder: UIViewRepresentable {
    let report: @MainActor (Bool) -> Void

    final class FinderView: UIView {
        var report: (@MainActor (Bool) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            report?(sequence(first: self as UIResponder, next: \.next).contains { $0 is UISplitViewController })
        }
    }

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.report = report
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {}
}
#endif

/// Opens the page after the one of a `FyreView` in the stack of the app.
///
/// The path of that stack belongs to the app, so each page opens the next one. It covers the whole `FyreView`, with the
/// dialogs, the banners and all else that this has around its page. So every page is in a `FyreView` of its own.
struct NextPageInStackOfApp: ViewModifier {
    let session: FyreTabSession
    /// The page or the opened view that the view shows. `nil` stands for the first page.
    let item: FyreStackItem?
    let isInStackOfApp: Bool
    let view: (FyreStackItem) -> FyreView

    func body(content: Content) -> some View {
        if isInStackOfApp {
            // Read here, so that SwiftUI follows it.
            let _ = session.item(after: item)
            content.navigationDestination(item: Binding(
                get: { session.item(after: item) },
                set: { if $0 == nil { session.goBack(to: item) } }
            )) { next in
                // Without `AnyView`, the type of a `FyreView` would contain itself.
                AnyView(view(next).environment(\.fyreIsInNavigationStack, true))
                    .modifier(NotesDestination(session: session, item: next))
                    .id(next)
            }
        } else {
            content
        }
    }
}

extension FyreTabSession {
    /// What the `FyreView` in front shows in a stack of the app. `nil` stands for the first page.
    var itemInFront: FyreStackItem? { isInStackOfApp ? stackItems(in: .app).last : nil }

    /// What shows the sheets and covers: the `FyreView` in front, as soon as SwiftUI has shown it.
    var itemWithModals: FyreStackItem? {
        itemInFront.flatMap { isDestinationMounted($0.mountKey) ? $0 : nil }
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
