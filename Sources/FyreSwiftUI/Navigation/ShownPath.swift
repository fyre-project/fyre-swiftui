import SwiftUI

/// The path of a native stack, as SwiftUI gets it: the first change in a turn of the main thread at once, and all others
/// together in the next turn.
///
/// SwiftUI takes over only the first two or three changes of a path in one turn, and then stays at a wrong page. With a
/// `Binding` that has a `get` and a `set`, every update of the view around the stack counts as a change, too, because SwiftUI
/// cannot compare closures. It can compare a binding to a property of an object, so this is one.
@MainActor
@Observable
final class ShownPath<Path: Equatable> {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// What the tab wants to show, and what it does when the user goes back.
    @ObservationIgnored var tab: Binding<Path>
    @ObservationIgnored private var shown: Path
    /// The path without a page, if the first page has to wait for the next turn, too.
    @ObservationIgnored private let empty: Path?
    @ObservationIgnored private var isWaiting = false
    /// Changes when SwiftUI has to read the path again.
    private var turn = 0
    /// How often the tab has kept a page that the user wanted to leave, because the page asks first.
    private(set) var refusals = 0

    init(_ tab: Binding<Path>, empty: Path?) {
        self.tab = tab
        self.empty = empty
        shown = empty ?? tab.wrappedValue
    }

    var path: Path {
        get {
            _ = turn
            let wanted = tab.wrappedValue
            if wanted != shown, !isWaiting {
                if shown != empty { shown = wanted }
                waitForNextTurn()
            }
            return shown
        }
        set {
            shown = newValue
            tab.wrappedValue = newValue
            if tab.wrappedValue != newValue, !isWaiting {
                // The page keeps its views only if SwiftUI hears of it in the same turn.
                shown = tab.wrappedValue
                refusals += 1
            }
            waitForNextTurn()
        }
    }

    /// The path, as another binding after each refusal. SwiftUI does not look again at a stack that has the same binding and the
    /// same path as before, and the page that it has just taken away would never come back.
    subscript(refusals: Int) -> Path {
        get { path }
        set { path = newValue }
    }

    private func waitForNextTurn() {
        guard !isWaiting else { return }
        isWaiting = true
        Task {
            isWaiting = false
            guard tab.wrappedValue != shown else { return }
            if shown == empty {
                shown = tab.wrappedValue
                waitForNextTurn()
            }
            turn += 1
        }
    }
}

/// Gives a native stack the path that the tab wants, as a ``ShownPath``.
struct FollowsTab<Path: Equatable, Content: View>: View {
    let tab: Binding<Path>
    let content: (Binding<Path>) -> Content
    @State private var shown: ShownPath<Path>

    /// With an `empty` path, the first page comes one turn later.
    init(_ tab: Binding<Path>, empty: Path? = nil, @ViewBuilder content: @escaping (Binding<Path>) -> Content) {
        self.tab = tab
        self.content = content
        _shown = State(initialValue: ShownPath(tab, empty: empty))
    }

    var body: some View {
        let _ = shown.tab = tab
        // Read here, so that SwiftUI follows it.
        let _ = shown.path
        @Bindable var shown = shown
        content($shown[shown.refusals])
    }
}
