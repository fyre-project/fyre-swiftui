import Dispatch

/// Runs `operation` on a thread of its own, which it may block.
///
/// All tasks together get as many threads as the computer has processors. If a few tests block theirs while they
/// wait for another task, that task never gets one, and the whole run hangs.
func onOwnThread(_ operation: @Sendable () async -> Void) async {
    await withTaskExecutorPreference(OwnThread()) { await operation() }
}

private final class OwnThread: TaskExecutor {
    private let queue = DispatchQueue(label: "Own thread")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
