#if os(macOS)
import AppKit
import FyreBridge

/// Says when another app comes to the front, and when this one quits. On a Mac, `scenePhase` changes at neither of them.
@MainActor
final class FyreAppObserver {
    /// Only a test changes this. Nothing else in its process may hear that the app ends.
    static var center = NotificationCenter.default

    private var center: NotificationCenter?
    private var tokens: [any NSObjectProtocol] = []

    isolated deinit { stop() }

    func start(onLeave: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) {
        stop()
        let center = Self.center
        self.center = center
        tokens = [(NSApplication.willResignActiveNotification, onLeave), (NSApplication.willTerminateNotification, onEnd)].map { name, action in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in MainActor.assumeIsolated { action() } }
        }
        // An app can allow the system to end it without a word, for example when the user logs out.
        ProcessInfo.processInfo.disableSuddenTermination()
    }

    func stop() {
        guard !tokens.isEmpty else { return }
        for token in tokens { center?.removeObserver(token) }
        tokens = []
        ProcessInfo.processInfo.enableSuddenTermination()
    }
}

extension FyreEngine {
    /// The app is gone when this returns. Until then, the pages still hear that they are hidden, because many of them store something in that
    /// moment, and the engine writes it.
    func finishBeforeEnd(within limit: Duration = .seconds(1)) {
        var isDone = false
        Task {
            await hidePagesAndFlushStorage()
            isDone = true
        }
        let end = ContinuousClock.now + limit
        while !isDone, ContinuousClock.now < end { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
    }
}
#endif
