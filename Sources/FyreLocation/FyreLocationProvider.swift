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
///
/// It only works in an app whose `Info.plist` says why it wants to know the location, in
/// `NSLocationWhenInUseUsageDescription`.
public final class FyreLocationProvider: FyreGeolocationCapability, Sendable {
    public let capabilityID: String
    public let isAvailable: Bool
    /// How long to wait for a position once the user has allowed it, if the page does not say.
    public let timeout: Duration

    private let customRequestHandler: (@Sendable () async throws -> FyreGeolocationCoordinates)?

    public init(
        capabilityID: String = FyreCapabilityID.geolocation,
        timeout: Duration = .seconds(15)
    ) {
        self.capabilityID = capabilityID
        #if canImport(CoreLocation)
        // Without this text, the system never asks the user.
        self.isAvailable = Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
        #else
        self.isAvailable = false
        #endif
        self.timeout = timeout
        self.customRequestHandler = nil
    }

    /// Creates a provider backed by a custom handler (for deterministic unit tests).
    public init(
        capabilityID: String = FyreCapabilityID.geolocation,
        timeout: Duration = .seconds(15),
        requestPosition: @escaping @Sendable () async throws -> FyreGeolocationCoordinates
    ) {
        self.capabilityID = capabilityID
        self.isAvailable = true
        self.timeout = timeout
        self.customRequestHandler = requestPosition
    }

    public func requestCurrentPosition(
        highAccuracy: Bool = false,
        timeout: Duration? = nil
    ) async throws -> FyreGeolocationCoordinates {
        if let customRequestHandler {
            return try await customRequestHandler()
        }
        #if canImport(CoreLocation)
        if isAvailable {
            return try await CoreLocationOneShotRequest.execute(
                highAccuracy: highAccuracy,
                timeout: timeout ?? self.timeout
            ).get()
        }
        #endif
        throw FyreCallError.noPosition
    }
}

extension FyreCallError {
    static let noPosition = FyreCallError(.notReadable, "The device does not know where it is.")
    static let locationRefused = FyreCallError(.notAllowed, "The user or the system does not allow the app to know the location.")
}

typealias FyreLocationOutcome = Result<FyreGeolocationCoordinates, FyreCallError>

/// Race-free single-shot continuation gate guaranteeing that cancellation or timeout
/// completing before `withCheckedContinuation` registers never hangs, and at most one
/// caller wins completion.
internal final class FyreLocationOneShotGate: Sendable {
    private enum State: Sendable {
        case pending
        case waiting(CheckedContinuation<FyreLocationOutcome, Never>)
        case finished(FyreLocationOutcome)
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
    func install(_ continuation: CheckedContinuation<FyreLocationOutcome, Never>) -> Bool {
        enum Action {
            case start
            case resumeImmediately(FyreLocationOutcome)
        }

        let action: Action = state.withLock { state in
            switch state {
            case .finished(let outcome):
                return .resumeImmediately(outcome)
            case .pending:
                if Task.isCancelled {
                    state = .finished(.failure(.noPosition))
                    return .resumeImmediately(.failure(.noPosition))
                }
                state = .waiting(continuation)
                return .start
            case .waiting:
                return .resumeImmediately(.failure(.noPosition))
            }
        }

        switch action {
        case .start:
            return true
        case .resumeImmediately(let outcome):
            continuation.resume(returning: outcome)
            return false
        }
    }

    /// Transitions the gate to `.finished` once, returning `true` for the winning caller
    /// and resuming any waiting continuation.
    @discardableResult
    func complete(with outcome: FyreLocationOutcome) -> Bool {
        let result: (won: Bool, continuation: CheckedContinuation<FyreLocationOutcome, Never>?) = state.withLock { state in
            switch state {
            case .finished:
                return (false, nil)
            case .pending:
                state = .finished(outcome)
                return (true, nil)
            case .waiting(let continuation):
                state = .finished(outcome)
                return (true, continuation)
            }
        }
        result.continuation?.resume(returning: outcome)
        return result.won
    }
}

#if canImport(CoreLocation)
@MainActor
private final class CoreLocationOneShotRequest: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let gate = FyreLocationOneShotGate()
    private let timeout: Duration
    private var timeoutTask: Task<Void, Never>?

    private init(highAccuracy: Bool, timeout: Duration) {
        self.timeout = timeout
        super.init()
        // The same as in Safari.
        manager.desiredAccuracy = highAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
    }

    static func execute(highAccuracy: Bool, timeout: Duration) async -> FyreLocationOutcome {
        guard !Task.isCancelled else { return .failure(.noPosition) }
        let request = CoreLocationOneShotRequest(highAccuracy: highAccuracy, timeout: timeout)
        return await withTaskCancellationHandler {
            await request.run()
        } onCancel: {
            request.cancelFromAnyThread()
        }
    }

    private func run() async -> FyreLocationOutcome {
        await withCheckedContinuation { continuation in
            guard gate.install(continuation) else {
                return
            }

            manager.delegate = self

            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                requestLocationIfAllowed()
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

    /// The time that the user takes to decide does not count.
    private func requestLocationIfAllowed() {
        guard Self.isAuthorized(manager.authorizationStatus) else {
            finish(with: .failure(.locationRefused))
            return
        }
        guard timeoutTask == nil else { return }
        timeoutTask = Task { [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            self?.finish(with: .failure(.noPosition))
        }
        manager.requestLocation()
    }

    private nonisolated func cancelFromAnyThread() {
        guard gate.complete(with: .failure(.noPosition)) else { return }
        Task { @MainActor in
            self.teardownManager()
        }
    }

    private func finish(with outcome: FyreLocationOutcome) {
        guard gate.complete(with: outcome) else { return }
        teardownManager()
    }

    private func teardownManager() {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager.stopUpdatingLocation()
        manager.delegate = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, !self.gate.isFinished, self.manager.authorizationStatus != .notDetermined else { return }
            self.requestLocationIfAllowed()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // A negative accuracy means that the position is not known.
        guard let location = locations.last, location.horizontalAccuracy >= 0 else { return }
        let coords = FyreGeolocationCoordinates(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracy: location.horizontalAccuracy,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            altitudeAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            heading: location.course >= 0 ? location.course : nil,
            speed: location.speed >= 0 ? location.speed : nil
        )
        Task { @MainActor [weak self] in
            self?.finish(with: .success(coords))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let isRefused = (error as? CLError)?.code == .denied
        Task { @MainActor [weak self] in
            self?.finish(with: .failure(isRefused ? .locationRefused : .noPosition))
        }
    }
}
#endif
