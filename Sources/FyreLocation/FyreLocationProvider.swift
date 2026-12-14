import Foundation
import Synchronization
import FyreBridge
#if canImport(CoreLocation)
import CoreLocation
#endif

/// Opt-in `CoreLocation` provider implementing ``FyreGeolocationCapability`` for `navigator.geolocation`.
///
/// Packaged as a separate SwiftPM library (`FyreLocation`) so apps that do not use geolocation
/// never link `CoreLocation` or trigger App Store privacy audit findings.
public final class FyreLocationProvider: FyreGeolocationCapability, Sendable {
    public let capabilityID: String
    public let timeout: Duration

    private let customRequestHandler: (@Sendable () async -> FyreGeolocationCoordinates?)?

    public init(
        capabilityID: String = FyreCapabilityID.geolocation,
        timeout: Duration = .seconds(15)
    ) {
        self.capabilityID = capabilityID
        self.timeout = timeout
        self.customRequestHandler = nil
    }

    /// Creates a provider backed by a custom handler (for deterministic unit tests).
    public init(
        capabilityID: String = FyreCapabilityID.geolocation,
        timeout: Duration = .seconds(15),
        requestPosition: @escaping @Sendable () async -> FyreGeolocationCoordinates?
    ) {
        self.capabilityID = capabilityID
        self.timeout = timeout
        self.customRequestHandler = requestPosition
    }

    public func requestCurrentPosition() async -> FyreGeolocationCoordinates? {
        if let customRequestHandler {
            return await customRequestHandler()
        }
        #if canImport(CoreLocation)
        return await CoreLocationOneShotRequest.execute(timeout: timeout)
        #else
        return nil
        #endif
    }
}

/// Race-free single-shot continuation gate guaranteeing that cancellation or timeout
/// completing before `withCheckedContinuation` registers never hangs, and at most one
/// caller wins completion.
internal final class FyreLocationOneShotGate: Sendable {
    private enum State: Sendable {
        case pending
        case waiting(CheckedContinuation<FyreGeolocationCoordinates?, Never>)
        case finished(FyreGeolocationCoordinates?)
    }

    private let state = Mutex<State>(.pending)

    var isFinished: Bool {
        state.withLock { state in
            if case .finished = state { return true }
            return false
        }
    }

    /// Registers `continuation` or resumes immediately if already completed or cancelled.
    /// Returns `true` iff the gate transitioned to `.waiting` and the caller should start location updates.
    func install(_ continuation: CheckedContinuation<FyreGeolocationCoordinates?, Never>) -> Bool {
        enum Action {
            case start
            case resumeImmediately(FyreGeolocationCoordinates?)
        }

        let action: Action = state.withLock { state in
            switch state {
            case .finished(let coords):
                return .resumeImmediately(coords)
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
        case .resumeImmediately(let coords):
            continuation.resume(returning: coords)
            return false
        }
    }

    /// Transitions the gate to `.finished` once, returning `true` for the winning caller
    /// and resuming any waiting continuation.
    @discardableResult
    func complete(with coordinates: FyreGeolocationCoordinates?) -> Bool {
        let outcome: (won: Bool, continuation: CheckedContinuation<FyreGeolocationCoordinates?, Never>?) = state.withLock { state in
            switch state {
            case .finished:
                return (false, nil)
            case .pending:
                state = .finished(coordinates)
                return (true, nil)
            case .waiting(let continuation):
                state = .finished(coordinates)
                return (true, continuation)
            }
        }
        outcome.continuation?.resume(returning: coordinates)
        return outcome.won
    }
}

#if canImport(CoreLocation)
@MainActor
private final class CoreLocationOneShotRequest: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let gate = FyreLocationOneShotGate()
    private var timeoutTask: Task<Void, Never>?

    static func execute(timeout: Duration) async -> FyreGeolocationCoordinates? {
        guard !Task.isCancelled else { return nil }
        let request = CoreLocationOneShotRequest()
        return await withTaskCancellationHandler {
            await request.run(timeout: timeout)
        } onCancel: {
            request.cancelFromAnyThread()
        }
    }

    private func run(timeout: Duration) async -> FyreGeolocationCoordinates? {
        await withCheckedContinuation { continuation in
            guard gate.install(continuation) else {
                return
            }

            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters

            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(with: nil)
            }

            let status = manager.authorizationStatus
            if Self.isAuthorized(status) {
                manager.requestLocation()
            } else if status == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                finish(with: nil)
            }

            // Guard against off-main cancellation winning immediately after install().
            if gate.isFinished {
                teardownManager()
            }
        }
    }

    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        #if os(macOS)
        return status == .authorizedAlways
        #elseif os(tvOS) || os(visionOS)
        return status == .authorizedWhenInUse
        #else
        return status == .authorizedWhenInUse || status == .authorizedAlways
        #endif
    }

    private nonisolated func cancelFromAnyThread() {
        guard gate.complete(with: nil) else { return }
        Task { @MainActor in
            self.teardownManager()
        }
    }

    private func finish(with coordinates: FyreGeolocationCoordinates?) {
        guard gate.complete(with: coordinates) else { return }
        teardownManager()
    }

    private func teardownManager() {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager.stopUpdatingLocation()
        manager.delegate = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, !self.gate.isFinished else { return }
            if Self.isAuthorized(status) {
                self.manager.requestLocation()
            } else if status != .notDetermined {
                self.finish(with: nil)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let coords = FyreGeolocationCoordinates(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracy: max(0, location.horizontalAccuracy),
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            altitudeAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            heading: location.course >= 0 ? location.course : nil,
            speed: location.speed >= 0 ? location.speed : nil
        )
        Task { @MainActor [weak self] in
            self?.finish(with: coords)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in
            self?.finish(with: nil)
        }
    }
}
#endif
