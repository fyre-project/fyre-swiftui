import SwiftUI
import FyreBridge

/// The pages of a `FyreView` that the app shows in a `NavigationStack` of its own, for example on a screen that it has
/// pushed. They all go into that stack, because SwiftUI cannot show another one inside of it. So there is only one bar.
struct PageInStackOfApp: View {
    let session: FyreTabSession
    /// How many pages and views are below this one.
    var position = 0

    @Environment(\.fyreNamespace) private var fyreNamespace

    var body: some View {
        let items = session.stackItems(in: .client(above: nil))
        SwiftUI.Group {
            if position == 0 {
                ClientPageView(session: session, entry: session.navigation.rootEntry)
            } else if position <= items.count {
                let item = items[position - 1]
                SwiftUI.Group {
                    switch item {
                    case .page(let entry): ClientPageView(session: session, entry: entry)
                    case .view(let id): FyreOpenedViewContent(id: id, session: session)
                    }
                }
                .modifier(StackItemView(session: session, stackID: .client(above: nil), item: item))
                .id(item)
            }
        }
        .environment(\.fyreStackID, .client(above: nil))
        .environment(\.fyreIsOutsideOfStack, true)
        // The path of the stack belongs to the app. So each page opens the next one.
        .navigationDestination(isPresented: Binding(
            get: { items.count > position },
            set: { isPresented in
                let items = session.stackItems(in: .client(above: nil))
                if !isPresented, items.count > position {
                    session.setStackItems(Array(items.prefix(position)), in: .client(above: nil))
                }
            }
        )) {
            AnyView(PageInStackOfApp(session: session, position: position + 1))
                .fyreSessionEnvironment(session, namespace: fyreNamespace)
        }
    }
}

extension EnvironmentValues {
    /// Whether the app shows a `FyreView` in a `NavigationStack` of its own, for example on a screen that it has pushed.
    ///
    /// `FyreView` finds it out by itself on iOS, tvOS and visionOS, except in the first page of a stack in a split view.
    /// There, and on macOS and watchOS, the app has to say it:
    /// `FyreView(url: url, engine: engine).environment(\.fyreIsInNavigationStack, true)`.
    @Entry public var fyreIsInNavigationStack: Bool?
}

/// Tells the tab whether the app shows it in a `NavigationStack` of its own.
struct StackOfAppReader: View {
    let session: FyreTabSession

    @Environment(\.fyreIsInNavigationStack) private var isInNavigationStack

    var body: some View {
        SwiftUI.Group {
            #if os(macOS) || os(watchOS)
            SwiftUI.Color.clear
            #else
            Reader { if isInNavigationStack == nil { session.isInStackOfApp = $0 } }
            #endif
        }
        .onChange(of: isInNavigationStack, initial: true) { _, isInNavigationStack in
            if let isInNavigationStack { session.isInStackOfApp = isInNavigationStack }
        }
    }

    #if !os(macOS) && !os(watchOS)
    private struct Reader: UIViewRepresentable {
        let report: @MainActor (Bool) -> Void

        final class ReaderView: UIView {
            var report: (@MainActor (Bool) -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard window != nil else { return }
                Task { report?(isInStack) }
            }

            private var isInStack: Bool {
                let responders = Array(sequence(first: self as UIResponder, next: \.next))
                guard let stack = responders.lazy.compactMap({ $0 as? UINavigationController }).first else { return false }
                // Each column of a split view has such a controller too, but only a stack can show several pages in it.
                guard let columns = stack.splitViewController else { return true }
                return !columns.isCollapsed && !responders.contains { $0 === stack.viewControllers.first }
            }
        }

        func makeUIView(context: Context) -> ReaderView {
            let view = ReaderView()
            view.report = report
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: ReaderView, context: Context) {}
    }
    #endif
}
