#if os(macOS)
import AppKit
import FyreBridge

/// Says when another app comes to the front, and when this one quits. On a Mac, `scenePhase` changes at neither of them.
@MainActor
final class FyreAppObserver {
    /// Only a test changes this. Nothing else in its process may hear that the app ends.
    static var center = NotificationCenter.default
}
#endif
