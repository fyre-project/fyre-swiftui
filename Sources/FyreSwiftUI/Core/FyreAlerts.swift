import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Holds a sheet, a cover or a popover back while an alert opens.
///
/// SwiftUI loses what an app opens in this half second: its content runs, but nobody sees it, and no later sheet comes until the app starts
/// again. When the alert is fully open, SwiftUI does it right, also if the alert closes again. On a Mac, nothing gets lost.
@MainActor
@Observable
final class FyreAlerts {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    @ObservationIgnored private weak var session: FyreTabSession?
    /// When the page has asked for the last one.
    @ObservationIgnored private var lastRequest: (time: ContinuousClock.Instant, turn: Int)?
    @ObservationIgnored private var isAnybodyWaiting = false
    /// Changes when an alert begins to open, and when it is open.
    private var changes = 0

    init(session: FyreTabSession) { self.session = session }

    /// The page has just asked for an alert.
    func noteRequest() {
        #if !os(macOS)
        lastRequest = (.now, MainThreadTurn.current)
        changes += 1
        #endif
    }

    /// Whether something that SwiftUI has had open since `turn` can be open now, or something new if that is `nil`. A view that asks in its
    /// `body` hears when this changes.
    ///
    /// What is open stays when an alert comes in front of it. But if a page opens both in the same turn, only the alert can open at first.
    func allows(openSince turn: Int?) -> Bool {
        _ = changes
        guard isOneOpening else { return true }
        if let turn, turn != lastRequest?.turn { return true }
        if !isAnybodyWaiting {
            isAnybodyWaiting = true
            Task {
                while isOneOpening { try? await Task.sleep(for: .milliseconds(16)) }
                isAnybodyWaiting = false
                changes += 1
            }
        }
        return false
    }

    private var isOneOpening: Bool {
        #if os(macOS)
        return false
        #else
        #if os(watchOS)
        // The system says nothing about an alert here. In a simulator, it needs 0.6 seconds, and a watch can be slower.
        let time = Duration.seconds(1)
        #else
        // UIKit only shows an alert a moment after the page has asked for it. If it cannot, nobody waits for long.
        let time = Duration.milliseconds(500)
        #endif
        return session?.isAlertOpening ?? (lastRequest.map { .now - $0.time < time } == true)
        #endif
    }
}

/// Tells whether two things have happened in the same turn of the main thread.
@MainActor
enum MainThreadTurn {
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

private extension FyreTabSession {
    /// Whether an alert in front of the window still opens. `nil` if there is none, or if the system does not say it.
    var isAlertOpening: Bool? {
        #if canImport(UIKit) && !os(watchOS)
        #if os(tvOS)
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        #endif
        var controller = window?.rootViewController
        while let next = controller?.presentedViewController {
            if next is UIAlertController { return next.isBeingPresented }
            controller = next
        }
        #endif
        return nil
    }
}
