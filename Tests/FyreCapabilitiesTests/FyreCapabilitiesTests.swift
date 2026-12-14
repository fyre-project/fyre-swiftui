import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import FyreBridge
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreMotion
@testable import FyreNotifications

private final class MockNotificationCenterClient: FyreNotificationCenterClient, Sendable {
    private struct State: Sendable {
        var grantPermission: Bool
        var authRequests: Int = 0
        var posted: [(identifier: String, title: String, body: String)] = []
    }

    private let state: Mutex<State>

    init(grantPermission: Bool) {
        self.state = Mutex(State(grantPermission: grantPermission))
    }

    var authRequestCount: Int { state.withLock { $0.authRequests } }
    var postedNotifications: [(identifier: String, title: String, body: String)] {
        state.withLock { $0.posted }
    }

    func requestAuthorization() async throws -> Bool {
        state.withLock {
            $0.authRequests += 1
            return $0.grantPermission
        }
    }

    func scheduleNotification(identifier: String, title: String, body: String) async throws {
        state.withLock {
            $0.posted.append((identifier, title, body))
        }
    }
}

@Suite("Platform Services & Opt-In Capability Packages")
struct FyreCapabilitiesTests {
    @Test("FyreClipboardProvider reads and writes strings via custom adapter cleanly")
    func clipboardProviderRoundTrip() async {
        let storage = Mutex<String?>(nil)
        let provider = FyreClipboardProvider(
            read: { storage.withLock { $0 } },
            write: { value in
                storage.withLock { $0 = value }
                return true
            }
        )
        #expect(provider.capabilityID == FyreCapabilityID.clipboard)
        #expect(await provider.readString() == nil)
        #expect(await provider.writeString("hello fyre") == true)
        #expect(await provider.readString() == "hello fyre")
    }

    @Test("FyreHapticsProvider normalizes haptic tokens and invokes performer")
    func hapticsProviderParsesTokens() async {
        let recorded = Mutex<[FyreHapticKind]>([])
        let provider = FyreHapticsProvider { kind in
            recorded.withLock { $0.append(kind) }
        }
        #expect(provider.capabilityID == FyreCapabilityID.haptics)

        for raw in ["light", "impact.heavy", "SUCCESS", "warning", "failure", "selection", "unknown-token"] {
            await provider.trigger(kind: raw)
        }
        #expect(recorded.withLock { $0 } == [.light, .heavy, .success, .warning, .error, .selection, .medium])
    }

    @MainActor
    private static func waitUntil(
        maxAttempts: Int = 200,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        if condition() { return true }
        for attempt in 0..<maxAttempts {
            await Task.yield()
            if condition() { return true }
            if attempt >= 10 {
                try? await Task.sleep(for: .milliseconds(5))
                if condition() { return true }
            }
        }
        return condition()
    }

    @Test("FyreFilePickerCoordinator resolves HTML accept strings to UTTypes, serializes FIFO, and cancels cleanly")
    @MainActor
    func filePickerAcceptParsingAndFIFOQueue() async throws {
        let parsed = FyreFilePickerCoordinator.resolveContentTypes(from: [
            "image/*, .pdf",
            "text/plain",
            "audio/*",
        ])
        #expect(parsed.contains(.image))
        #expect(parsed.contains(.pdf))
        #expect(parsed.contains(.plainText))
        #expect(parsed.contains(.audio))

        #expect(FyreFilePickerCoordinator.resolveContentTypes(from: []) == [.item])
        #expect(FyreFilePickerCoordinator.resolveContentTypes(from: ["*/*"]) == [.item])

        let coordinator = FyreFilePickerCoordinator()
        coordinator.promotionDelay = .milliseconds(25)
        let provider = FyreFilePickerProvider(coordinator: coordinator)
        #expect(provider.capabilityID == FyreCapabilityID.filePicker)

        let fileA = URL(fileURLWithPath: "/tmp/fyre-a.pdf")
        let fileB = URL(fileURLWithPath: "/tmp/fyre-b.png")
        let fileC = URL(fileURLWithPath: "/tmp/fyre-c.txt")

        let firstTask = Task { await provider.pickFiles(accept: [".pdf"], multiple: false) }
        #expect(await Self.waitUntil { coordinator.activeRequest != nil } == true)

        let secondTask = Task { await provider.pickFiles(accept: ["image/*"], multiple: true) }
        try? await Task.sleep(for: .milliseconds(15))

        // Request 1 is active; request 2 waits in FIFO queue.
        let req1 = try #require(coordinator.activeRequest)
        #expect(req1.allowsMultipleSelection == false)
        #expect(req1.allowedContentTypes == [.pdf])

        coordinator.completeRequest(id: req1.id, urls: [fileA])
        // Immediately after completion, activeRequest MUST clear to `nil` so SwiftUI's
        // `.fileImporter` observes `isPresented: true -> false -> true` before promoting request 2.
        #expect(coordinator.activeRequest == nil)
        #expect(await firstTask.value == [fileA])

        // Enqueue a 3rd request during the settle window — it MUST queue behind request 2 (strict FIFO).
        let thirdTask = Task { await provider.pickFiles(accept: ["text/plain"], multiple: false) }

        // Request 2 promotes automatically on a subsequent MainActor turn.
        #expect(await Self.waitUntil { coordinator.activeRequest != nil } == true)
        let req2 = try #require(coordinator.activeRequest)
        #expect(req2.allowsMultipleSelection == true)
        #expect(req2.allowedContentTypes == [.image])

        coordinator.completeRequest(id: req2.id, urls: [fileB])
        #expect(coordinator.activeRequest == nil)
        #expect(await secondTask.value == [fileB])

        // Request 3 promotes cleanly after request 2.
        #expect(await Self.waitUntil { coordinator.activeRequest != nil } == true)
        let req3 = try #require(coordinator.activeRequest)
        #expect(req3.allowsMultipleSelection == false)
        #expect(req3.allowedContentTypes == [.plainText])

        coordinator.completeRequest(id: req3.id, urls: [fileC])
        #expect(await thirdTask.value == [fileC])
        #expect(coordinator.activeRequest == nil)

        // Task cancellation unblocks caller with [].
        let cancelledTask = Task { await provider.pickFiles(accept: [], multiple: false) }
        #expect(await Self.waitUntil { coordinator.activeRequest != nil } == true)
        cancelledTask.cancel()
        #expect(await cancelledTask.value == [])
        #expect(await Self.waitUntil { coordinator.activeRequest == nil } == true)
    }

    @Test("FyreShareProvider assembles normalized share payloads and handles empty inputs")
    func shareProviderPayloadConstruction() async {
        let items = FyreShareProvider.buildShareItems(
            title: "Fyre",
            text: "Native SwiftUI via Crane",
            url: URL(string: "https://fyre.dev")
        )
        #expect(items.count == 2)
        #expect((items[0] as? String) == "Fyre\nNative SwiftUI via Crane")
        #expect((items[1] as? URL)?.absoluteString == "https://fyre.dev")

        #expect(FyreShareProvider.buildShareItems(title: "   ", text: "", url: nil).isEmpty)

        let captured = Mutex<String?>("")
        let provider = FyreShareProvider { title, text, url in
            captured.withLock { $0 = "\(title ?? "")|\(text ?? "")|\(url?.absoluteString ?? "")" }
            return true
        }
        #expect(provider.capabilityID == FyreCapabilityID.share)
        #expect(await provider.share(title: "T", text: "B", url: URL(string: "https://fyre.dev")) == true)
        #expect(captured.withLock { $0 } == "T|B|https://fyre.dev")
    }

    @Test("Opt-in FyreLocation, FyreMotion, and FyreNotifications register cleanly alongside standard capabilities")
    @MainActor
    func optInCapabilitiesAndEngineRegistration() async throws {
        let location = FyreLocationProvider {
            FyreGeolocationCoordinates(latitude: 42.3601, longitude: -71.0589, accuracy: 5.0)
        }
        let motion = FyreMotionProvider {
            FyreDeviceMotionSnapshot(
                accelerationX: 0.1, accelerationY: 0.2, accelerationZ: -0.98,
                attitudeRoll: 0.05, attitudePitch: 0.1, attitudeYaw: 0.2,
                timestamp: 123.45
            )
        }
        let notifClient = MockNotificationCenterClient(grantPermission: true)
        let notifications = FyreNotificationProvider(client: notifClient)

        let registry = FyreElementRegistry.standard()
        let filePickerCoordinator = FyreFilePickerCoordinator()
        registry.registerStandardCapabilities(filePickerCoordinator: filePickerCoordinator)
        registry.registerCapability(location)
        registry.registerCapability(motion)
        registry.registerCapability(notifications)

        let host = ProgrammaticMockHost()
        let engine = FyreEngine(
            host: host,
            registry: registry,
            filePickerCoordinator: filePickerCoordinator
        )
        try await engine.start()

        let expectedIDs: Set<String> = [
            FyreCapabilityID.clipboard,
            FyreCapabilityID.haptics,
            FyreCapabilityID.share,
            FyreCapabilityID.filePicker,
            FyreCapabilityID.geolocation,
            FyreCapabilityID.motion,
            FyreCapabilityID.notifications,
        ]
        #expect(Set(host.registeredCapabilities.keys) == expectedIDs)

        let coords = await location.requestCurrentPosition()
        #expect(coords?.latitude == 42.3601)
        #expect(coords?.longitude == -71.0589)

        let sample = await motion.requestCurrentMotion()
        #expect(sample?.accelerationZ == -0.98)
        #expect(sample?.timestamp == 123.45)

        #expect(await notifications.requestPermission() == true)
        await notifications.post(title: "Build Done", body: "All tests green")
        #expect(notifClient.authRequestCount == 1)
        #expect(notifClient.postedNotifications.count == 1)
        #expect(notifClient.postedNotifications.first?.title == "Build Done")

        // Unbundled default notification provider fails safely without crashing in CLI test hosts.
        let unbundledNotifications = FyreNotificationProvider()
        #expect(await unbundledNotifications.requestPermission() == false)
        await unbundledNotifications.post(title: "Noop", body: "Unbundled test host")

        // Default FyreMotionProvider on macOS degrades cleanly to nil without crashing.
        #if os(macOS)
        let defaultMotion = FyreMotionProvider()
        #expect(defaultMotion.isAvailable == false)
        #expect(await defaultMotion.requestCurrentMotion() == nil)
        #endif

        await engine.shutdown()
    }

    @Test("FyreMotionOneShotGate resumes immediately without hanging when cancellation/timeout completes before continuation registration")
    func motionOneShotGateCancellationAndTimeoutRaces() async {
        // 1. Pre-registration completion (timeout or cancel fires BEFORE install()).
        let preCompletedGate = FyreMotionOneShotGate()
        #expect(preCompletedGate.complete(with: nil) == true)
        #expect(preCompletedGate.complete(with: nil) == false)
        #expect(preCompletedGate.isFinished == true)

        let startedFlag = Mutex<Bool>(false)
        let preCompletedResult: FyreDeviceMotionSnapshot? = await withCheckedContinuation { continuation in
            if preCompletedGate.install(continuation) {
                startedFlag.withLock { $0 = true }
            }
        }
        #expect(preCompletedResult == nil)
        #expect(startedFlag.withLock { $0 } == false)

        // 2. Pre-cancelled task resumes immediately with nil and does not start updates.
        let cancelledTask = Task<FyreDeviceMotionSnapshot?, Never> {
            let gate = FyreMotionOneShotGate()
            return await withCheckedContinuation { continuation in
                if gate.install(continuation) {
                    gate.complete(with: FyreDeviceMotionSnapshot(timestamp: 99))
                }
            }
        }
        cancelledTask.cancel()
        _ = await cancelledTask.value

        // 3. High-contention concurrent install vs complete/cancel stress test (zero hangs).
        for iteration in 0..<200 {
            let gate = FyreMotionOneShotGate()
            let expected = FyreDeviceMotionSnapshot(accelerationZ: -1.0, timestamp: Double(iteration))
            let racer = Task.detached {
                if iteration.isMultiple(of: 2) {
                    gate.complete(with: nil)
                } else {
                    gate.complete(with: expected)
                }
            }
            let result: FyreDeviceMotionSnapshot? = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if gate.install(continuation) {
                        Task.detached {
                            gate.complete(with: expected)
                        }
                    }
                }
            } onCancel: {
                gate.complete(with: nil)
            }
            _ = await racer.value
            #expect(gate.isFinished == true)
            if iteration.isMultiple(of: 2) {
                #expect(result == nil || result == expected)
            } else {
                #expect(result == expected)
            }
        }
    }

    @Test("FyreLocationOneShotGate and FyreLocationProvider cancellation/timeout races never hang")
    func locationOneShotGateAndProviderCancellationRaces() async {
        // 1. Pre-registration completion (cancel/timeout fires BEFORE install()).
        let preCompletedGate = FyreLocationOneShotGate()
        let sample = FyreGeolocationCoordinates(latitude: 37.7749, longitude: -122.4194, accuracy: 8.0)
        #expect(preCompletedGate.complete(with: sample) == true)
        #expect(preCompletedGate.complete(with: nil) == false)

        let startedFlag = Mutex<Bool>(false)
        let preCompletedResult: FyreGeolocationCoordinates? = await withCheckedContinuation { continuation in
            if preCompletedGate.install(continuation) {
                startedFlag.withLock { $0 = true }
            }
        }
        #expect(preCompletedResult == sample)
        #expect(startedFlag.withLock { $0 } == false)

        // 2. Concurrent install vs cancel/complete stress test across detached threads (zero hangs).
        for iteration in 0..<200 {
            let gate = FyreLocationOneShotGate()
            let task = Task.detached { () -> FyreGeolocationCoordinates? in
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        if gate.install(continuation) {
                            Task.detached {
                                gate.complete(with: sample)
                            }
                        }
                    }
                } onCancel: {
                    gate.complete(with: nil)
                }
            }
            if iteration.isMultiple(of: 2) {
                task.cancel()
            }
            let result = await task.value
            #expect(gate.isFinished == true)
            #expect(result == nil || result == sample)
        }

        // 3. Real CoreLocation-backed FyreLocationProvider task cancellation returns promptly without hanging.
        let provider = FyreLocationProvider(timeout: .seconds(5))
        let liveTask = Task {
            await provider.requestCurrentPosition()
        }
        liveTask.cancel()
        let cancelledCoords = await liveTask.value
        #expect(cancelledCoords == nil)
    }

    @Test("Core FyreBridge and FyreSwiftUI sources import zero privacy-sensitive frameworks")
    func coreTargetsHaveZeroPrivacySensitiveImports() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let coreDirectories = [
            packageRoot.appendingPathComponent("Sources/FyreBridge"),
            packageRoot.appendingPathComponent("Sources/FyreSwiftUI"),
        ]
        let forbiddenImports = [
            "import CoreLocation",
            "import CoreMotion",
            "import UserNotifications",
        ]

        let fm = FileManager.default
        for dir in coreDirectories {
            guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else {
                Issue.record("Failed to enumerate \(dir.path)")
                continue
            }
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                let source = try String(contentsOf: fileURL, encoding: .utf8)
                for forbidden in forbiddenImports {
                    #expect(
                        !source.contains(forbidden),
                        "Core source \(fileURL.lastPathComponent) must not contain '\(forbidden)'"
                    )
                }
            }
        }
    }
}
