import SwiftUI

/// The path of a native stack, as SwiftUI gets it: one change after the other, and the next one only when the stack has come to rest.
///
/// With a `Binding` that has a `get` and a `set`, every update of the view around the stack counts as a change, because SwiftUI cannot
/// compare closures. It can compare a binding to a property of an object, so this is one.
@MainActor
@Observable
final class ShownPath<Path: NativePath>: StackUser {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// What the tab wants to show, and what it does when the user goes back.
    @ObservationIgnored var tab: Binding<Path>
    /// The native stack that gets the path.
    @ObservationIgnored let stack: NativeStack
    @ObservationIgnored private var shown = Path.withoutPages
    /// Whether the first page has to wait for the next turn, too.
    @ObservationIgnored private let isFirstPageLate: Bool
    @ObservationIgnored private var isWaiting = false
    /// Whether it has waited in vain, and changes the stack in any case.
    @ObservationIgnored private var isTired = false
    @ObservationIgnored private var hasChangedInThisTurn = false
    /// Changes when SwiftUI has to read the path again.
    private var turn = 0
    /// How often the tab has kept a page that the user wanted to leave, because the page asks first.
    private(set) var refusals = 0

    init(_ tab: Binding<Path>, in stack: NativeStack, isFirstPageLate: Bool = false) {
        self.tab = tab
        self.stack = stack
        self.isFirstPageLate = isFirstPageLate
    }

    private var wanted: Path { tab.wrappedValue }
    var wantsChange: Bool { wanted != shown }
    var closesPage: Bool { shown != .withoutPages && wanted == .withoutPages }

    var path: Path {
        get {
            _ = turn
            let wanted = wanted
            if wanted != shown, !isWaiting {
                if stack.canChange(for: self) || isTired, !isFirstPageLate || shown != .withoutPages {
                    shown = shown != .withoutPages && stack.closesFirst(shown) ? .withoutPages : wanted
                    waitForStack(hasChanged: true)
                } else {
                    waitForStack(hasChanged: false)
                }
            }
            return shown
        }
        set {
            // SwiftUI can also write what it has already. Then the user has done nothing, and the tab can want something else by now.
            guard newValue != shown else { return }
            shown = newValue
            tab.wrappedValue = newValue
            if tab.wrappedValue != newValue, !hasChangedInThisTurn {
                // The page keeps its views only if SwiftUI hears of it in the same turn.
                shown = tab.wrappedValue
                refusals += 1
            }
            waitForStack(hasChanged: true)
        }
    }

    /// The path, as another binding after each refusal. SwiftUI does not look again at a stack that has the same binding and the
    /// same path as before, and the page that it has just taken away would never come back.
    subscript(refusals: Int) -> Path {
        get { path }
        set { path = newValue }
    }

    /// Lets SwiftUI read the path again when the stack can change again, if the tab wants something else by then.
    private func waitForStack(hasChanged: Bool) {
        if hasChanged {
            (hasChangedInThisTurn, isTired) = (true, false)
            Task { hasChangedInThisTurn = false }
        }
        guard !isWaiting else { return }
        isWaiting = true
        if hasChanged { stack.beginChange(by: self) }
        Task {
            if hasChanged {
                await stack.finishChange { shown.leads(to: $0) }
            } else {
                isTired = await !stack.rest { stack.canChange(for: self) }
            }
            isWaiting = false
            let wanted = wanted
            guard wanted != shown else { return }
            if isFirstPageLate, shown == .withoutPages {
                shown = wanted
                waitForStack(hasChanged: true)
            }
            turn += 1
        }
    }
}

/// Gives a native stack the path that the tab wants, as a ``ShownPath``.
struct FollowsTab<Path: NativePath, Content: View>: View {
    let tab: Binding<Path>
    let content: (Binding<Path>, NativeStack) -> Content
    @State private var shown: ShownPath<Path>

    /// The content gets the path and the first `stack`, and needs ``FindsStack`` at the page in front of which the others open. If the
    /// first page of the path `isFirstPageLate`, it comes one turn later.
    init(
        _ tab: Binding<Path>, in stack: NativeStack = NativeStack(), isFirstPageLate: Bool = false,
        @ViewBuilder content: @escaping (Binding<Path>, NativeStack) -> Content
    ) {
        self.tab = tab
        self.content = content
        _shown = State(initialValue: ShownPath(tab, in: stack, isFirstPageLate: isFirstPageLate))
    }

    var body: some View {
        let _ = shown.tab = tab
        // Read here, so that SwiftUI follows it.
        let _ = shown.path
        @Bindable var shown = shown
        content($shown[shown.refusals], shown.stack)
    }
}
