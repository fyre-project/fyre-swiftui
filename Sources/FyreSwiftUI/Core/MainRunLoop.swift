import Foundation

enum MainRunLoop {
    /// Runs `work` when the system has laid out and drawn all views that have changed until now.
    ///
    /// It does that once the main thread has nothing else to do, also while the user drags something, and in an observer of its own. This one
    /// comes right after it.
    @MainActor
    static func afterLayout(_ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, .max) { _, _ in
            MainActor.assumeIsolated(work)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        // The loop can be waiting already.
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
