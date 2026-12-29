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
    /// How often a page has come in place of another one in the tab (``FyreTabSession/changesInPlace``).
    @ObservationIgnored private let changesInPlace: () -> Int
    /// The native stack that gets the path.
    @ObservationIgnored let stack: NativeStack
    /// Whether a path in place does not wait for an alert. That needs ``ChangesInPlace`` around the stack, so that it never slides.
    @ObservationIgnored private let changesAtOnce: Bool
    @ObservationIgnored private var shown = Path.withoutPages
    @ObservationIgnored private var isWaiting = false
    /// Whether it has waited in vain, and changes the stack in any case.
    @ObservationIgnored private var isTired = false
    @ObservationIgnored private var hasChangedInThisTurn = false
    /// What the tab has wanted at the last look, and how many pages had come in place by then.
    @ObservationIgnored private var last: (path: Path, changesInPlace: Int)?
    /// Whether the tab wants its path because a page has come in place of another one. Then nothing slides, however late the path comes.
    @ObservationIgnored private(set) var isInPlace = false
    /// Changes when SwiftUI has to read the path again.
    private var turn = 0
    /// How often the tab has kept a page that the user wanted to leave, because the page asks first.
    private(set) var refusals = 0

    init(_ tab: Binding<Path>, in stack: NativeStack, changesAtOnce: Bool = false, changesInPlace: @escaping () -> Int) {
        self.tab = tab
        self.stack = stack
        self.changesAtOnce = changesAtOnce
        self.changesInPlace = changesInPlace
    }

    private var wanted: Path { tab.wrappedValue }
    var wantsChange: Bool { wanted != shown }
    var closesPage: Bool { shown != .withoutPages && wanted == .withoutPages }
    var hasPages: Bool { shown != .withoutPages }
    private var opensPage: Bool { shown == .withoutPages && wanted != .withoutPages }

    var path: Path {
        get {
            _ = turn
            let wanted = wanted
            noteReason(for: wanted)
            let atOnce = isInPlace && changesAtOnce
            let opening = shown == .withoutPages && wanted != .withoutPages
            if wanted != shown, atOnce || !isWaiting {
                let canOpen = !(opening && stack.hasOtherPage(for: self))
                if stack.canChange(for: self, opening: opening, atOnce: atOnce) || isTired && canOpen {
                    shown = shown != .withoutPages && stack.closesFirst(shown) ? .withoutPages : wanted
                    waitForStack(hasChanged: true, slides: !atOnce)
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

    /// Finds out why the tab wants another path than at the last look.
    private func noteReason(for wanted: Path) {
        let now = (path: wanted, changesInPlace: changesInPlace())
        if let last, last.path != now.path { isInPlace = last.changesInPlace != now.changesInPlace }
        last = now
    }

    /// Lets SwiftUI read the path again when the stack can change again, if the tab wants something else by then.
    private func waitForStack(hasChanged: Bool, slides: Bool = true) {
        if hasChanged {
            stack.add(self)
            (hasChangedInThisTurn, isTired) = (true, false)
            Task { hasChangedInThisTurn = false }
        }
        guard !isWaiting else { return }
        isWaiting = true
        if hasChanged { stack.beginChange(by: self, slides: slides) }
        Task {
            if hasChanged {
                await stack.finishChange(slides: slides) { shown.leads(to: $0) }
            } else {
                isTired = await !stack.rest {
                    stack.canChange(for: self, opening: self.opensPage, atOnce: self.isInPlace && self.changesAtOnce)
                }
            }
            isWaiting = false
            let wanted = wanted
            guard wanted != shown else { return }
            noteReason(for: wanted)
            // SwiftUI has already shown the rest of the page, without an animation. This update has to say so again.
            withTransaction(\.disablesAnimations, isInPlace) { turn += 1 }
        }
    }
}

/// Gives a native stack the path that the tab wants, as a ``ShownPath``.
struct FollowsTab<Path: NativePath, Content: View>: View {
    let tab: Binding<Path>
    let content: (Binding<Path>, NativeStack) -> Content
    @State private var shown: ShownPath<Path>

    /// The content gets the path and the first `stack`, and needs ``FindsStack`` at the page in front of which the others open. A page
    /// in place `changesAtOnce` a stack with ``ChangesInPlace`` around it, also while an alert closes.
    init(
        _ tab: Binding<Path>, of session: FyreTabSession?, in stack: NativeStack = NativeStack(), changesAtOnce: Bool = false,
        @ViewBuilder content: @escaping (Binding<Path>, NativeStack) -> Content
    ) {
        self.tab = tab
        self.content = content
        _shown = State(initialValue: ShownPath(tab, in: stack, changesAtOnce: changesAtOnce) { [weak session] in session?.changesInPlace ?? 0 })
    }

    var body: some View {
        let _ = shown.tab = tab
        // Read here, so that SwiftUI follows it.
        let _ = shown.path
        @Bindable var shown = shown
        // A `navigationDestination` asks its binding whether it slides, and a `NavigationStack` asks the update. Any other binding stays as it is:
        // with a transaction of its own, a page would lose its views when it keeps the user who wants to go back.
        let path = $shown[shown.refusals]
        content(shown.isInPlace ? path.withoutAnimation : path, shown.stack)
            .onAppear { if shown.stack.sharesToolbar { shown.stack.add(shown) } }
            .onDisappear { if shown.stack.sharesToolbar { shown.stack.remove(shown) } }
    }
}

private extension Binding {
    var withoutAnimation: Self {
        var binding = self
        binding.transaction.disablesAnimations = true
        return binding
    }
}
