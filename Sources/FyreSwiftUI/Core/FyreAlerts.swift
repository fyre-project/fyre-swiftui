import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Lets an alert and a sheet, a cover or a popover open one after the other.
///
/// If one of them comes while the other still opens, which takes half a second, SwiftUI loses the second one. After a lost sheet, no other one
/// comes until the app starts again. So the second one waits until the first is fully there. After that, SwiftUI does what it always does: it
/// closes an alert for a sheet, and a sheet for an alert behind it. A Mac loses nothing: SwiftUI tells the app whatever it closes there.
@MainActor
@Observable
final class FyreAlerts {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    enum Kind { case alert, modal }

    /// How this platform tells whether an alert or modal has finished opening.
    enum Strategy {
        case immediate
        #if canImport(UIKit) && !os(watchOS)
        case uikit
        #endif
        case watch

        static var current: Self {
            #if os(macOS)
            .immediate
            #elseif canImport(UIKit) && !os(watchOS)
            .uikit
            #else
            .watch
            #endif
        }
    }

    /// Something that a page opens in front of itself.
    @MainActor
    final class Opening {
        /// Whether SwiftUI has heard of it. From then on, nothing takes it back, because UIKit can show it already.
        fileprivate var isKnown = false
        /// The turn of the main thread in which the page has asked for it.
        fileprivate var turn: Int?

        /// The page does not want it any more.
        func end() { (isKnown, turn) = (false, nil) }
    }

    /// How long a watch waits for an alert or sheet to finish opening, since watchOS has no public signal for it.
    ///
    /// On a quiet simulator an alert needs about 0.8 seconds and a sheet about 0.7 seconds; a busy simulator or slow Apple Watch can exceed one
    /// second (#500). Capping each step keeps a main-thread stall or wrist-down suspension from using up the wait before the animation runs.
    struct WatchWait {
        static let duration: Duration = .seconds(3)
        static let maxStep: Duration = .milliseconds(100)

        private var lastChecked: ContinuousClock.Instant
        private var elapsed: Duration = .zero

        init(startedAt: ContinuousClock.Instant) {
            lastChecked = startedAt
        }

        mutating func isWaiting(at now: ContinuousClock.Instant) -> Bool {
            let step = lastChecked.duration(to: now)
            if step > .zero {
                elapsed += min(step, Self.maxStep)
                lastChecked = now
            }
            return elapsed < Self.duration
        }
    }

    /// Something that SwiftUI has heard of.
    private struct News {
        #if canImport(UIKit) && !os(watchOS)
        /// Since when it could begin to open.
        var time: ContinuousClock.Instant
        /// What was in front of the page before.
        let before = NSHashTable<AnyObject>.weakObjects()
        #endif
        /// Active-time progress on a watch, where UIKit does not expose presented controllers.
        var watchWait: WatchWait

        init(startedAt: ContinuousClock.Instant) {
            #if canImport(UIKit) && !os(watchOS)
            time = startedAt
            #endif
            watchWait = WatchWait(startedAt: startedAt)
        }
    }

    @ObservationIgnored private weak var session: FyreTabSession?
    @ObservationIgnored private let strategy: Strategy
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    /// What is on its way to UIKit, which does not have it yet.
    @ObservationIgnored private var news: [Kind: News] = [:]
    @ObservationIgnored private var isLooking = false
    /// Changes when those who wait can try again.
    private var changes = 0

    init(
        session: FyreTabSession,
        strategy: Strategy = .current,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.session = session
        self.strategy = strategy
        self.now = now
    }

    /// Whether SwiftUI can hear of `opening` now. A view that asks in its `body` hears when this changes.
    ///
    /// `isSecond` says that something of the other kind goes first if the page asks for both in the same step.
    func allows(_ opening: Opening, as kind: Kind, isSecond: @autoclosure () -> Bool) -> Bool {
        if strategy == .immediate { return true }
        if opening.isKnown { return true }
        let turn = MainThreadTurn.current
        opening.turn = opening.turn ?? turn
        lookUntilNothingOpens()
        guard !isOpening(kind == .alert ? .modal : .alert), opening.turn != turn || !isSecond() else {
            _ = changes
            return false
        }
        opening.isKnown = true
        let one = News(startedAt: now())
        #if canImport(UIKit) && !os(watchOS)
        if strategy == .uikit {
            session?.controllersInFront.forEach(one.before.add)
        }
        #endif
        news[kind] = one
        return true
    }

    /// Whether a style on the page wants an alert of which SwiftUI has not heard yet.
    var isOneWanted: Bool {
        session?.contentsOfStyles.allObjects.contains { $0.isAlert && $0.isOpen && !$0.opening.isKnown } == true
    }

    /// Those who wait can try again after that.
    private func lookUntilNothingOpens() {
        guard !isLooking else { return }
        isLooking = true
        Task { [weak self] in
            await Task.yield()
            while let self, isOpening(.alert) || isOpening(.modal) { try? await Task.sleep(for: .milliseconds(16)) }
            guard let self else { return }
            (isLooking, news) = (false, [:])
            changes += 1
        }
    }

    private func isOpening(_ kind: Kind) -> Bool {
        let current = now()
        switch strategy {
        case .immediate:
            return false
        #if canImport(UIKit) && !os(watchOS)
        case .uikit:
            let controllers = session?.controllersInFront ?? []
            let shown = controllers.filter { ($0 is UIAlertController) == (kind == .alert) && !$0.isBeingDismissed }
            if let one = news[kind], !shown.allSatisfy(one.before.contains) { news[kind] = nil }
            if shown.contains(where: \.isBeingPresented) { return true }
            // SwiftUI often has to close something else first. On an Apple TV, that takes longer than on an iPhone.
            if controllers.contains(where: \.isBeingDismissed) { news[kind]?.time = current }
            // If it still does not come, it never will, for example in a hidden tab.
            return news[kind].map { $0.time.duration(to: current) < .seconds(1) } == true
        #endif
        case .watch:
            guard news[kind]?.watchWait.isWaiting(at: current) == true else {
                news[kind] = nil
                return false
            }
            return true
        }
    }
}

/// Tells whether two things have happened in the same turn of the main thread.
@MainActor
private enum MainThreadTurn {
    private static var number = 0
    private static var isCounting = false

    static var current: Int {
        if !isCounting {
            isCounting = true
            Task {
                isCounting = false
                number += 1
            }
        }
        return number
    }
}

#if canImport(UIKit) && !os(watchOS)
extension FyreTabSession {
    /// What UIKit shows in front of the page, from the lowest to the topmost.
    fileprivate var controllersInFront: [UIViewController] {
        #if os(tvOS)
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        #endif
        guard let root = window?.rootViewController else { return [] }
        return Array(controllers(from: root).dropFirst())
    }

    /// The controller of the page's window, and then what UIKit shows in front of the page, from the lowest to the topmost.
    func controllers(from root: UIViewController) -> [UIViewController] {
        var controllers = Array(sequence(first: root, next: \.presentedViewController))
        #if os(visionOS)
        // A tab bar is beside the window there. What a tab opens is in front of the bar, in a window of its own, and `root` does not know it.
        for opened in dialogHosts.compactMap({ $0.view?.window?.rootViewController }) where !controllers.contains(opened) {
            controllers += sequence(first: opened, next: \.presentedViewController)
        }
        #endif
        return controllers
    }
}
#endif
