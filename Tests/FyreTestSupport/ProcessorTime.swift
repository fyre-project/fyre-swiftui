import Darwin

/// The processor time `work` uses on this thread.
///
/// Use it to catch work that grows too fast with its input. The clock on the wall also counts the
/// time the machine spends on something else, so a limit measured with it fails on a busy machine.
public func processorTime(of work: () throws -> Void) rethrows -> Duration {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    try work()
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}

/// The processor time `work` uses on the main thread, without the time it waits.
@MainActor
public func processorTime(of work: @MainActor () async throws -> Void) async rethrows -> Duration {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    try await work()
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}
