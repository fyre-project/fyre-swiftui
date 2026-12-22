import Foundation
import Synchronization
import FyreBridge
#if canImport(CoreMotion)
import CoreMotion
#endif

/// Opt-in `CoreMotion` provider implementing ``FyreMotionCapability`` for
/// `DeviceMotionEvent` and `DeviceOrientationEvent`.
///
/// Packaged as a separate SwiftPM library (`FyreMotion`) so apps that do not use motion
/// sensors never link `CoreMotion`.
public final class FyreMotionProvider: FyreMotionCapability, Sendable {
    public let capabilityID: String
    public let sampleTimeout: Duration

    private let customHandler: (@Sendable () async throws -> FyreDeviceMotionSnapshot)?

    public init(
        capabilityID: String = FyreCapabilityID.motion,
        sampleTimeout: Duration = .seconds(2)
    ) {
        self.capabilityID = capabilityID
        self.sampleTimeout = sampleTimeout
        self.customHandler = nil
    }

    /// Creates a provider backed by a custom sampler (for deterministic unit tests).
    public init(
        capabilityID: String = FyreCapabilityID.motion,
        sampleTimeout: Duration = .seconds(2),
        sample: @escaping @Sendable () async throws -> FyreDeviceMotionSnapshot
    ) {
        self.capabilityID = capabilityID
        self.sampleTimeout = sampleTimeout
        self.customHandler = sample
    }

    /// Whether hardware device motion sensing is supported on the current OS/hardware.
    public var isAvailable: Bool {
        if customHandler != nil { return true }
        #if canImport(CoreMotion) && (os(iOS) || os(watchOS))
        return CMMotionManager().isDeviceMotionAvailable
        #else
        return false
        #endif
    }

    public func requestCurrentMotion() async throws -> FyreDeviceMotionSnapshot {
        if let customHandler {
            return try await customHandler()
        }
        #if canImport(CoreMotion) && (os(iOS) || os(watchOS))
        if let sample = await CoreMotionOneShotSampler.sample(timeout: sampleTimeout) {
            return sample
        }
        #endif
        throw FyreCallError(.notReadable, "The device does not know how it moves.")
    }
}

/// Race-free single-shot continuation gate guaranteeing that cancellation or timeout
/// completing before `withCheckedContinuation` registers never hangs, and at most one
/// caller wins completion.
internal final class FyreMotionOneShotGate: Sendable {
    private enum State: Sendable {
        case pending
        case waiting(CheckedContinuation<FyreDeviceMotionSnapshot?, Never>)
        case finished(FyreDeviceMotionSnapshot?)
    }

    private let state = Mutex<State>(.pending)

    var isFinished: Bool {
        state.withLock { state in
            if case .finished = state { return true }
            return false
        }
    }

    /// Registers `continuation` or resumes immediately if already completed or cancelled.
    /// Returns `true` iff the gate transitioned to `.waiting` and the caller should start sampling.
    func install(_ continuation: CheckedContinuation<FyreDeviceMotionSnapshot?, Never>) -> Bool {
        enum Action {
            case start
            case resumeImmediately(FyreDeviceMotionSnapshot?)
        }

        let action: Action = state.withLock { state in
            switch state {
            case .finished(let snapshot):
                return .resumeImmediately(snapshot)
            case .pending:
                if Task.isCancelled {
                    state = .finished(nil)
                    return .resumeImmediately(nil)
                }
                state = .waiting(continuation)
                return .start
            case .waiting:
                return .resumeImmediately(nil)
            }
        }

        switch action {
        case .start:
            return true
        case .resumeImmediately(let snapshot):
            continuation.resume(returning: snapshot)
            return false
        }
    }

    /// Transitions the gate to `.finished` once, returning `true` for the winning caller
    /// and resuming any waiting continuation.
    @discardableResult
    func complete(with snapshot: FyreDeviceMotionSnapshot?) -> Bool {
        let outcome: (won: Bool, continuation: CheckedContinuation<FyreDeviceMotionSnapshot?, Never>?) = state.withLock { state in
            switch state {
            case .finished:
                return (false, nil)
            case .pending:
                state = .finished(snapshot)
                return (true, nil)
            case .waiting(let continuation):
                state = .finished(snapshot)
                return (true, continuation)
            }
        }
        outcome.continuation?.resume(returning: snapshot)
        return outcome.won
    }
}

#if canImport(CoreMotion) && (os(iOS) || os(watchOS))
private final class CoreMotionOneShotSampler: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "dev.fyre.crane.motion"
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private let gate = FyreMotionOneShotGate()

    static func sample(timeout: Duration) async -> FyreDeviceMotionSnapshot? {
        guard !Task.isCancelled else { return nil }
        let sampler = CoreMotionOneShotSampler()
        guard sampler.manager.isDeviceMotionAvailable else { return nil }

        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            sampler.complete(with: nil)
        }
        defer { timeoutTask.cancel() }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard sampler.gate.install(continuation) else {
                    return
                }
                sampler.manager.deviceMotionUpdateInterval = 1.0 / 60.0
                sampler.manager.startDeviceMotionUpdates(to: sampler.queue) { [weak sampler] motion, _ in
                    guard let sampler else { return }
                    guard let motion else {
                        sampler.complete(with: nil)
                        return
                    }
                    let snapshot = FyreDeviceMotionSnapshot(
                        accelerationX: motion.userAcceleration.x,
                        accelerationY: motion.userAcceleration.y,
                        accelerationZ: motion.userAcceleration.z,
                        rotationRateAlpha: motion.rotationRate.z,
                        rotationRateBeta: motion.rotationRate.x,
                        rotationRateGamma: motion.rotationRate.y,
                        attitudeRoll: motion.attitude.roll,
                        attitudePitch: motion.attitude.pitch,
                        attitudeYaw: motion.attitude.yaw,
                        timestamp: motion.timestamp
                    )
                    sampler.complete(with: snapshot)
                }
                // Guard against cancellation/timeout winning immediately after install().
                if sampler.gate.isFinished {
                    sampler.manager.stopDeviceMotionUpdates()
                }
            }
        } onCancel: {
            sampler.complete(with: nil)
        }
    }

    private func complete(with snapshot: FyreDeviceMotionSnapshot?) {
        guard gate.complete(with: snapshot) else { return }
        manager.stopDeviceMotionUpdates()
    }
}
#endif
