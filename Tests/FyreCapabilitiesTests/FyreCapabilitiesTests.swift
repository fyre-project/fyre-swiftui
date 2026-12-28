#if os(macOS)
import AppKit
#endif
import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
import UserNotifications
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreMotion
@testable import FyreNotifications
import FyreTestSupport

private final class MockNotificationCenterClient: FyreNotificationCenterClient, Sendable {
    private struct State: Sendable {
        /// What the user will say.
        var answer: FyreNotificationPermission
        var permission = FyreNotificationPermission.undetermined
        var posted: [(identifier: String, title: String, body: String)] = []
    }

    private let state: Mutex<State>

    init(answer: FyreNotificationPermission) {
        self.state = Mutex(State(answer: answer))
    }

    var postedNotifications: [(identifier: String, title: String, body: String)] {
        state.withLock { $0.posted }
    }

    func permission() async -> FyreNotificationPermission {
        state.withLock { $0.permission }
    }

    func requestAuthorization() async throws {
        state.withLock { $0.permission = $0.answer }
    }

    func scheduleNotification(identifier: String, title: String, body: String) async throws -> Bool {
        state.withLock { $0.posted.append((identifier, title, body)) }
        return true
    }
}

@Suite("Platform Services & Opt-In Capability Packages", .oneAtATime)
struct FyreCapabilitiesTests {
    @Test("FyreClipboardProvider reads and writes strings via custom adapter cleanly")
    func clipboardProviderRoundTrip() async throws {
        let storage = Mutex<String?>(nil)
        let provider = FyreClipboardProvider(
            read: { storage.withLock { $0 } },
            write: { value in
                storage.withLock { $0 = value }
                return true
            }
        )
        #expect(provider.capabilityID == FyreCapabilityID.clipboard)
        #expect(try await provider.readString() == nil)
        #expect(await provider.writeString("hello fyre") == true)
        #expect(try await provider.readString() == "hello fyre")
    }

    #if os(macOS)
    @Test("A text that the system does not hand over is a refusal, and not an empty clipboard")
    func refusedPaste() throws {
        // Not the clipboard of the user: nobody else knows this one.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(try FyreClipboardProvider.text(on: pasteboard) == nil)

        pasteboard.setString("Hello", forType: .string)
        #expect(try FyreClipboardProvider.text(on: pasteboard) == "Hello")

        pasteboard.declareTypes([.string], owner: nil)
        let refusal = #expect(throws: FyreCallError.self) { try FyreClipboardProvider.text(on: pasteboard) }
        #expect(refusal?.name == .notAllowed)
    }
    #endif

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

    #if !os(tvOS)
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

        let fileA = URL(fileURLWithPath: "/tmp/fyre-a.pdf")
        let fileB = URL(fileURLWithPath: "/tmp/fyre-b.png")
        let fileC = URL(fileURLWithPath: "/tmp/fyre-c.txt")

        let firstTask = Task { try await coordinator.show(.files([.pdf], multiple: false), in: 1) }
        #expect(await waitUntil { coordinator.activeRequest != nil } == true)

        // Request 1 is active; request 2 waits in FIFO queue.
        let secondTask = Task { try await coordinator.show(.photos([.image], multiple: true), in: 1) }
        #expect(await waitUntil { coordinator.queuedRequestCount == 1 } == true)
        let req1 = try #require(coordinator.activeRequest)
        #expect(contentTypes(of: req1) == [.pdf])

        coordinator.completeRequest(id: req1.id, with: .success(.files([fileA])))
        // Immediately after completion, activeRequest MUST clear to `nil` so SwiftUI's
        // `.fileImporter` observes `isPresented: true -> false -> true` before promoting request 2.
        #expect(coordinator.activeRequest == nil)
        #expect(files(in: try await firstTask.value) == [fileA])

        // Enqueue a 3rd request during the settle window — it MUST queue behind request 2 (strict FIFO).
        let thirdTask = Task { try await coordinator.show(.files([.plainText], multiple: false), in: 1) }

        // Request 2 promotes automatically on a subsequent MainActor turn.
        #expect(await waitUntil { coordinator.activeRequest != nil } == true)
        let req2 = try #require(coordinator.activeRequest)
        #expect(contentTypes(of: req2) == [.image])

        coordinator.completeRequest(id: req2.id, with: .success(.files([fileB])))
        #expect(coordinator.activeRequest == nil)
        #expect(files(in: try await secondTask.value) == [fileB])

        // Request 3 promotes cleanly after request 2.
        #expect(await waitUntil { coordinator.activeRequest != nil } == true)
        let req3 = try #require(coordinator.activeRequest)
        #expect(contentTypes(of: req3) == [.plainText])

        coordinator.completeRequest(id: req3.id, with: .success(.files([fileC])))
        #expect(files(in: try await thirdTask.value) == [fileC])
        #expect(coordinator.activeRequest == nil)

        // A cancelled task is a cancelled dialog.
        let cancelledTask = Task { try await coordinator.show(.files([.item], multiple: false), in: 1) }
        #expect(await waitUntil { coordinator.activeRequest != nil } == true)
        cancelledTask.cancel()
        #expect(files(in: try await cancelledTask.value) == nil)
        #expect(await waitUntil { coordinator.activeRequest == nil } == true)
    }

    private func contentTypes(of request: FyreFilePickerRequest) -> [UTType] {
        switch request.dialog {
        case .files(let types, _), .photos(let types, _): types
        case .save: []
        }
    }

    /// The files in an answer, or `nil` if the user has cancelled.
    private func files(in answer: FyreFilePickerRequest.Answer) -> [URL]? {
        if case .files(let files) = answer { files } else { nil }
    }
    #endif

    @Test("FyreShareProvider assembles normalized share payloads and handles empty inputs")
    func shareProviderPayloadConstruction() async throws {
        let items = FyreShareProvider.buildShareItems(
            title: "Fyre",
            text: "Native SwiftUI via Crane",
            url: URL(string: "https://fyre.dev")
        )
        #expect(items.count == 2)
        #expect((items[0] as? String) == "Fyre\nNative SwiftUI via Crane")
        #expect((items[1] as? URL)?.absoluteString == "https://fyre.dev/")

        #expect(FyreShareProvider.buildShareItems(title: "   ", text: "", url: nil).isEmpty)

        let captured = Mutex<String?>("")
        let provider = FyreShareProvider { title, text, url in
            captured.withLock { $0 = "\(title ?? "")|\(text ?? "")|\(url?.absoluteString ?? "")" }
            return true
        }
        #expect(provider.capabilityID == FyreCapabilityID.share)
        #expect(try await provider.share(title: "T", text: "B", url: URL(string: "https://fyre.dev")) == true)
        #expect(captured.withLock { $0 } == "T|B|https://fyre.dev")
    }

    #if !os(tvOS)
    @Test("An engine turns on what needs no permission, and the app can leave some of it out")
    @MainActor
    func standardCapabilities() async throws {
        // An iPad and a Vision Pro cannot do it.
        let haptics: Set = FyreHapticsProvider().isAvailable ? [FyreCapabilityID.haptics] : []
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        engine.registry.unregisterCapability(id: FyreCapabilityID.clipboard)
        try await engine.start()
        #expect(Set(host.registeredCapabilities.keys) == haptics.union([
            FyreCapabilityID.filePicker, FyreCapabilityID.files, FyreCapabilityID.share,
        ]))

        // Without the picker, a page has no capability for files.
        engine.registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        await engine.maintenanceTask?.value
        #expect(Set(host.registeredCapabilities.keys) == haptics.union([FyreCapabilityID.share]))
        await engine.shutdown()
    }
    #endif

    #if os(macOS)
    @Test("A capability that does not work here is not registered")
    @MainActor
    func unavailableCapabilities() {
        // This test runs outside of an app, and a Mac does not know how it moves.
        let registry = FyreElementRegistry()
        registry.registerCapability(FyreLocationProvider())
        registry.registerCapability(FyreMotionProvider())
        registry.registerCapability(FyreNotificationProvider())
        #expect(registry.registeredCapabilityIDs == [])

        registry.registerCapability(FyreLocationProvider(requestPosition: { throw FyreCallError.noPosition }))
        #expect(registry.registeredCapabilityIDs == [FyreCapabilityID.geolocation])
    }
    #endif

    @Test("A notification is only posted if the user has allowed it", arguments: [
        FyreNotificationPermission.granted, .denied, .undetermined,
    ])
    func notifications(answer: FyreNotificationPermission) async throws {
        let client = MockNotificationCenterClient(answer: answer)
        let provider = FyreNotificationProvider(client: client)
        let tooEarly = await #expect(throws: FyreCallError.self) { _ = try await provider.post(id: "1", title: "Early", body: "") }
        #expect(tooEarly?.name == .notAllowed)

        #expect(try await provider.requestPermission() == answer)
        do {
            #expect(try await provider.post(id: "1", title: "Done", body: "Now"))
        } catch {
            #expect((error as? FyreCallError)?.name == .notAllowed)
        }
        #expect(client.postedNotifications.map(\.title) == (answer == .granted ? ["Done"] : []))
    }

    #if !os(tvOS)
    @Test("What a page posts while the app is in front is shown, unless the app has a delegate that does not show it")
    @MainActor
    func notificationsInFront() {
        final class Center: FyreNotificationDelegateHolder {
            var delegate: (any UNUserNotificationCenterDelegate)?
        }
        final class Silent: NSObject, UNUserNotificationCenterDelegate {}
        final class Showing: NSObject, UNUserNotificationCenterDelegate {
            func userNotificationCenter(
                _ center: UNUserNotificationCenter,
                willPresent notification: UNNotification
            ) async -> UNNotificationPresentationOptions { [.banner] }
        }

        let center = Center()
        #expect(FyreNotificationPresenter.canShow(in: center) { true })
        #expect(center.delegate === FyreNotificationPresenter.shared)
        #expect(FyreNotificationPresenter.canShow(in: center) { true })

        // A notification of the app itself stays as hidden as without a delegate.
        #expect(FyreNotificationPresenter.options(for: "dev.fyre.notification.1") == [.banner, .list, .sound])
        #expect(FyreNotificationPresenter.options(for: "reminder") == [])

        let silent = Silent()
        center.delegate = silent
        #expect(!FyreNotificationPresenter.canShow(in: center) { true })
        #expect(FyreNotificationPresenter.canShow(in: center) { false })
        #expect(center.delegate === silent)

        let showing = Showing()
        center.delegate = showing
        #expect(FyreNotificationPresenter.canShow(in: center) { true })
        #expect(center.delegate === showing)
    }
    #endif

    #if os(macOS)
    @Test("Sharing on a Mac says what the user did in the menu")
    @MainActor
    func shareMenu() async throws {
        struct Failure: Error {}
        let picker = NSSharingServicePicker(items: ["Hello"])
        let service = NSSharingService(title: "Test", image: NSImage(), alternateImage: nil) {}
        func outcome(_ user: @escaping (FyreShareOutcome) -> Void) async throws -> Bool {
            let outcome = FyreShareOutcome()
            return try await outcome.value { user(outcome) } close: {}
        }

        #expect(try await !outcome { $0.sharingServicePicker(picker, didChoose: nil) })
        #expect(try await outcome {
            $0.sharingServicePicker(picker, didChoose: service)
            $0.sharingService(service, didShareItems: [])
        })
        #expect(try await !outcome {
            $0.sharingServicePicker(picker, didChoose: service)
            $0.sharingService(service, didFailToShareItems: [], error: CocoaError(.userCancelled))
        })
        await #expect(throws: Failure.self) {
            try await outcome { $0.sharingService(service, didFailToShareItems: [], error: Failure()) }
        }
    }

    @Test("The share menu closes when the tab closes")
    @MainActor
    func abandonedShareMenu() async throws {
        let outcome = FyreShareOutcome()
        var isOpen = false
        let share = Task { try await outcome.value { isOpen = true } close: { isOpen = false } }
        #expect(await waitUntil { isOpen })
        share.cancel()
        #expect(try await !share.value)
        #expect(!isOpen)
    }
    #endif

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

    @Test("FyreLocationOneShotGate never hangs in cancellation/timeout races, nor does FyreLocationProvider outside of an app")
    func locationOneShotGateAndProviderCancellationRaces() async {
        // 1. Pre-registration completion (cancel/timeout fires BEFORE install()).
        let preCompletedGate = FyreLocationOneShotGate()
        let sample = FyreGeolocationCoordinates(latitude: 37.7749, longitude: -122.4194, accuracy: 8.0)
        #expect(preCompletedGate.complete(with: .success(sample)) == true)
        #expect(preCompletedGate.complete(with: .failure(.noPosition)) == false)

        let startedFlag = Mutex<Bool>(false)
        let preCompletedResult: FyreLocationOutcome = await withCheckedContinuation { continuation in
            if preCompletedGate.install(continuation) {
                startedFlag.withLock { $0 = true }
            }
        }
        #expect(preCompletedResult == .success(sample))
        #expect(startedFlag.withLock { $0 } == false)

        // 2. Concurrent install vs cancel/complete stress test across detached threads (zero hangs).
        for iteration in 0..<200 {
            let gate = FyreLocationOneShotGate()
            let task = Task.detached { () -> FyreLocationOutcome in
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        if gate.install(continuation) {
                            Task.detached {
                                gate.complete(with: .success(sample))
                            }
                        }
                    }
                } onCancel: {
                    gate.complete(with: .failure(.noPosition))
                }
            }
            if iteration.isMultiple(of: 2) {
                task.cancel()
            }
            let result = await task.value
            #expect(gate.isFinished == true)
            #expect(result == .failure(.noPosition) || result == .success(sample))
        }

        // 3. Outside of an app, the system cannot ask the user. So nobody waits for that. In a simulator it can.
        #if os(macOS)
        await #expect(throws: FyreCallError.noPosition) { try await FyreLocationProvider().requestCurrentPosition() }
        #endif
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
