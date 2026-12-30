import CoreFoundation

/// Waits until `condition` holds, and says whether it did.
///
/// Tests wait for something to happen, never for some time to pass: how long the work takes depends
/// on the machine and on whatever else it is doing. The wait ends as soon as the condition holds. It
/// gives up only when `timeout` has passed *and* the condition has been checked `minimumChecks` times,
/// because on a busy machine the time can run out before the awaited work has had a turn.
///
/// To show that something does *not* happen, send something else after it through the same queue,
/// wait for that, and check that nothing came before it.
@MainActor
public func waitUntil(
    timeout: Duration = .seconds(30),
    minimumChecks: Int = 200,
    pollInterval: Duration = .milliseconds(5),
    condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    // Cap each check's time so a single stall still lets fast checks finish their turns, while slow checks
    // (such as drawHierarchy snapshots on visionOS) cannot stretch a 30-second timeout into 1,000 seconds.
    let perCheckCap = timeout > .zero ? timeout / 5 : .zero
    var conditionTime = Duration.zero
    var checks = 0
    while true {
        let checkStart = ContinuousClock.now
        if condition() {
            return true
        }
        if timeout > .zero {
            conditionTime += min(checkStart.duration(to: .now), perCheckCap)
        }
        checks += 1
        let hasEnoughChecks = checks >= minimumChecks || (timeout > .zero && conditionTime >= timeout)
        if Task.isCancelled || (hasEnoughChecks && ContinuousClock.now >= deadline) {
            return false
        }
        // Work that is already queued only needs its turn. Anything slower needs time as well, and callers
        // that pass a calmer pollInterval want breathing room from the first check.
        if checks <= 10 && pollInterval <= .milliseconds(5) {
            await Task.yield()
        } else {
            try? await Task.sleep(for: pollInterval)
        }
    }
}

/// Whether `condition` holds now and for the next 700 ms.
///
/// Only for what SwiftUI or a timer of the client could undo a moment later. The client looks 300 ms after the way back whether a field has
/// the keyboard, and once took it away then (#454).
@MainActor
public func staysTrue(_ condition: @MainActor () -> Bool) async -> Bool {
    await !waitUntil(timeout: .milliseconds(700), minimumChecks: 100) { !condition() }
}

/// Runs `reaction` at the start of the first turn of the main run loop in which `condition` holds, where the next tap or key
/// would come. Says whether there was one.
///
/// So this shows what happens when the user is quicker than SwiftUI.
@MainActor
public func react(
    to condition: @escaping @MainActor () -> Bool, with reaction: @escaping @MainActor () -> Void
) async -> Bool {
    var hasReacted = false
    // Events come after everything that begins a turn.
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue, true, .max) { _, _ in
        MainActor.assumeIsolated {
            guard !hasReacted, condition() else { return }
            hasReacted = true
            reaction()
        }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    defer { CFRunLoopObserverInvalidate(observer) }
    return await waitUntil { hasReacted }
}

/// Waits until `value` has stopped changing, and returns it.
///
/// Use it before clicking on something that may still be moving, such as a page that slides in.
@MainActor
public func waitUntilStill<Value: Equatable>(
    timeout: Duration = .seconds(30),
    _ value: @MainActor () -> Value?
) async -> Value? {
    var last: Value?
    var unchanged = 0
    let stoppedChanging = await waitUntil(timeout: timeout) {
        let current = value()
        unchanged = current != nil && current == last ? unchanged + 1 : 0
        last = current
        // The first ten checks come one right after the other. The rest are 5 ms apart, which
        // leaves time for several frames.
        return unchanged >= 20
    }
    return stoppedChanging ? last : nil
}
