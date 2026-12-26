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

    @ObservationIgnored private weak var session: FyreTabSession?
    /// When SwiftUI has heard of the last one of each kind.
    @ObservationIgnored private var lastOpenings: [Kind: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var isAnybodyWaiting = false
    /// Changes when those who wait can try again.
    private var changes = 0

    init(session: FyreTabSession) { self.session = session }

    /// Whether SwiftUI can hear of `opening` now. A view that asks in its `body` hears when this changes.
    ///
    /// `isSecond` says that something of the other kind goes first if the page asks for both in the same step.
    func allows(_ opening: Opening, as kind: Kind, isSecond: @autoclosure () -> Bool) -> Bool {
        #if os(macOS)
        return true
        #else
        if opening.isKnown { return true }
        _ = changes
        let turn = MainThreadTurn.current
        opening.turn = opening.turn ?? turn
        guard !isOpening(kind == .alert ? .modal : .alert), opening.turn != turn || !isSecond() else {
            tryAgainLater()
            return false
        }
        opening.isKnown = true
        lastOpenings[kind] = .now
        return true
        #endif
    }

    /// Whether a style on the page wants an alert of which SwiftUI has not heard yet.
    var isOneWanted: Bool {
        session?.contentsOfStyles.allObjects.contains { $0.isAlert && $0.isOpen && !$0.opening.isKnown } == true
    }

    private func tryAgainLater() {
        guard !isAnybodyWaiting else { return }
        isAnybodyWaiting = true
        Task {
            await Task.yield()
            while isOpening(.alert) || isOpening(.modal) { try? await Task.sleep(for: .milliseconds(16)) }
            isAnybodyWaiting = false
            changes += 1
        }
    }

    private func isOpening(_ kind: Kind) -> Bool {
        let time = lastOpenings[kind].map { $0.duration(to: .now) }
        #if canImport(UIKit) && !os(watchOS)
        let shown = session?.controllersInFront.filter { ($0 is UIAlertController) == (kind == .alert) } ?? []
        if shown.contains(where: \.isBeingPresented) { return true }
        if kind == .alert, !shown.isEmpty { return false }
        // UIKit begins a moment after SwiftUI has heard of it. If it cannot, nobody waits for long.
        return time.map { $0 < .milliseconds(500) } == true
        #else
        // A watch says nothing about it. In a simulator, an alert needs 0.6 seconds, and a watch can be slower.
        return time.map { $0 < .seconds(1) } == true
        #endif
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
private extension FyreTabSession {
    /// What UIKit shows in front of the page, from the lowest to the topmost.
    var controllersInFront: [UIViewController] {
        #if os(tvOS)
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        #endif
        guard let root = window?.rootViewController else { return [] }
        return Array(sequence(first: root, next: \.presentedViewController).dropFirst())
    }
}
#endif
