import Foundation
#if os(macOS)
import AppKit
#elseif os(iOS) && !targetEnvironment(simulator)
import UIKit
#endif
import FyreCraneMock
#if SWIFT_PACKAGE
import FyreSwiftUI
#else
@testable import FyreSwiftUI
#endif
import Synchronization
import Testing

/// Runs the tests of a suite one by one, and never at the same time as another suite with this trait.
///
/// Every suite that tests `FyreSwiftUI` needs it. Such tests run on the main actor, so running them side by
/// side saves no time. They also share the screen, the keyboard focus and `FyreDiagnostics`, so side by side
/// they would disturb each other. Each test starts with fresh diagnostics: nothing has been reported yet,
/// nobody listens, and warnings count in release builds too. On a Mac, a test fails if it leaves a window open.
public struct OneAtATimeTrait: SuiteTrait, TestTrait, TestScoping {
    @TaskLocal private static var hasTurn = false
    /// A test that takes a dialog away itself says so. Otherwise it fails if the client had to bring one back.
    @MainActor public static var takesDialogsAway = false

    public var isRecursive: Bool { true }

    /// The trait acts once around the whole suite, and once around every test case in it.
    public func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        test.isSuite || testCase != nil ? self : nil
    }

    @MainActor
    public func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        #if os(macOS)
        BackgroundApp.start()
        refusePanels()
        #if SWIFT_PACKAGE
        // macOS keeps a list of all files with this mark for whoever works on this Mac.
        FyreFileMark.action.withLock { $0 = { _, _ in } }
        #endif
        #elseif os(iOS) || os(visionOS)
        OwnPasteboards.use()
        #endif
        FyreMemoryPressureMonitor.listensToSystem = false
        _ = Self.hasEngine
        // A test takes part in the turn of its suite.
        let needsTurn = !Self.hasTurn
        if needsTurn { await Turn.take() }
        defer { if needsTurn { Turn.pass() } }

        try await Self.$hasTurn.withValue(true) {
            if test.isSuite {
                let serialized = ParallelizationTrait.serialized
                try await serialized.provideScope(for: test, testCase: testCase, performing: function)
            } else {
                FyreDiagnostics.minimumSeverity = .warning
                FyreDiagnostics.onEvent = nil
                FyreDiagnostics.resetDeduplication()
                // If the client had to bring a dialog back, something is wrong, although the page goes on.
                Self.takesDialogsAway = false
                var lostDialogs = 0
                let observer = FyreDiagnostics.addObserver { if $0.code == "FYRE-VIEW-003" { lostDialogs += 1 } }
                defer {
                    FyreDiagnostics.removeObserver(observer)
                    if lostDialogs > 0, !Self.takesDialogsAway { Issue.record("A dialog got lost, and the client had to open it again", sourceLocation: test.sourceLocation) }
                }
                #if os(macOS)
                defer {
                    await closeWindows(leftBy: test)
                    emptyQueue()
                }
                #elseif os(iOS) && !targetEnvironment(simulator)
                // Keep the screen on before any thermal pause or non-window suite, so the device does not lock.
                UIApplication.shared.isIdleTimerDisabled = true
                await ThermalPause.shared.waitIfWarm()
                #endif
                try await function()
            }
        }
    }

    #if os(macOS)
    /// A tab that opens without a view looks at the windows of the app. So a window must not stay for the next test.
    @MainActor
    private func closeWindows(leftBy test: Test) async {
        // The system can offer passwords next to a login form, and leaves that window open for a while.
        var windows: [NSWindow] {
            NSApplication.shared.windows.filter { $0.isVisible && "\(type(of: $0))" != "SPRoundedWindow" }
        }
        // A sheet, a menu or a popover may still be on its way out.
        guard await !waitUntil(timeout: .seconds(5), condition: { windows.isEmpty }) else { return }
        let names = windows.map { "\(type(of: $0)) (\(Int($0.frame.width)) x \(Int($0.frame.height)))" }.joined(separator: ", ")
        Issue.record("The test has left windows open: \(names)", sourceLocation: test.sourceLocation)
        for window in windows {
            window.sheetParent?.endSheet(window)
            window.orderOut(nil)
        }
    }
    #endif

    #if os(macOS)
    /// An app takes each event out of its queue, but here nobody does, and each window leaves one there. If nobody takes any while 1,000 of them
    /// wait, macOS drops the next ones. Then the mouse of a test never goes up.
    @MainActor
    private func emptyQueue() {
        NSApplication.shared.discardEvents(matching: .any, before: nil)
    }

    /// Does for the body of an exit test, which runs in a process of its own, what the trait does for a test.
    @MainActor
    public static func inOwnProcess(_ body: () async throws -> Void) async rethrows {
        BackgroundApp.start()
        FyreMemoryPressureMonitor.listensToSystem = false
        await Turn.take()
        defer { Turn.pass() }
        try await $hasTurn.withValue(true) { try await body() }
    }
    #endif

    /// Without an engine, the client refuses every address, and not every test that has one makes an engine.
    @MainActor private static let hasEngine: Bool = {
        _ = FyreEngine(host: ProgrammaticMockHost())
        return true
    }()

    /// Whether a window can open here. A task that has started in the engine belongs to no test, so it is enough that a suite has its turn.
    @MainActor public static var mayOpenWindows: Bool { hasTurn || Test.current == nil && Turn.isTaken }

    @MainActor
    static func requireTurn() {
        precondition(mayOpenWindows, "The suite of a test that creates a HostedWindow needs the .oneAtATime trait")
    }
}

extension Trait where Self == OneAtATimeTrait {
    /// Runs the tests of this suite one by one, and never at the same time as another suite with this trait.
    public static var oneAtATime: Self { Self() }
}

/// Waits before a test while a physical iOS device is warm (`.fair`), so that it does not get `.serious` during the tests (#269).
///
/// On an iPad with iPadOS 26.7, something outside of the test app ended it now and then with `SIGKILL`, always at a multiple of
/// five seconds on the same clock. In the three runs that also recorded the heat, this was right after the change from `.fair` to
/// `.serious`. An app without tests went on in both runs that were tried. So the heat is the likely reason, but nobody has proven
/// that, or that the apps of users are safe.
///
/// If the device is cool (`.nominal`) or already hotter (`.serious` or `.critical`), waiting returns at once. If it is still
/// `.fair` after `limit`, for example in a warm room, later calls do not wait until that changes or `retryAfter` has passed.
@MainActor
public final class ThermalPause {
    public static let shared = ThermalPause()

    private let thermalState: @MainActor () -> ProcessInfo.ThermalState
    private let notifications: NotificationCenter
    private let limit: Duration
    private let retryAfter: Duration
    private var gaveUpAt: ContinuousClock.Instant?

    public init(
        thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState },
        notifications: NotificationCenter = .default,
        limit: Duration = .seconds(120),
        retryAfter: Duration = .seconds(300)
    ) {
        self.thermalState = thermalState
        self.notifications = notifications
        self.limit = limit
        self.retryAfter = retryAfter
    }

    /// Waits while the device is in `.fair`, until its thermal state changes or `limit` expires.
    /// Returns whether the device is cool (`.nominal`) when waiting ends.
    @discardableResult
    public func waitIfWarm() async -> Bool {
        let current = thermalState()
        guard current == .fair else {
            gaveUpAt = nil
            return current == .nominal
        }
        if let gaveUpAt, gaveUpAt.duration(to: .now) < retryAfter {
            return false
        }
        let didLeaveFair = await waitUntilNotFair()
        gaveUpAt = didLeaveFair ? nil : .now
        return thermalState() == .nominal
    }

    private func waitUntilNotFair() async -> Bool {
        let wait = ThermalWait(notifications: notifications)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                wait.start(continuation: continuation, thermalState: thermalState, limit: limit)
            }
        } onCancel: {
            Task { @MainActor in
                wait.finish(false)
            }
        }
    }
}

@MainActor
private final class ThermalWait {
    private let notifications: NotificationCenter
    private var continuation: CheckedContinuation<Bool, Never>?
    private var observer: (any NSObjectProtocol)?
    private var timer: Task<Void, Never>?

    init(notifications: NotificationCenter) {
        self.notifications = notifications
    }

    func start(
        continuation: CheckedContinuation<Bool, Never>,
        thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState,
        limit: Duration
    ) {
        self.continuation = continuation
        if Task.isCancelled {
            finish(false)
            return
        }
        observer = notifications.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if thermalState() != .fair { self?.finish(true) }
            }
        }
        // Re-check after registering the observer so a notification posted just before is not missed.
        if thermalState() != .fair {
            finish(true)
            return
        }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: limit)
            self?.finish(thermalState() != .fair)
        }
    }

    func finish(_ didLeaveFair: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        if let observer { notifications.removeObserver(observer) }
        observer = nil
        timer?.cancel()
        timer = nil
        continuation.resume(returning: didLeaveFair)
    }
}

/// The suites wait here for their turn, first come, first served.
@MainActor
private enum Turn {
    private(set) static var isTaken = false
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func take() async {
        guard isTaken else {
            isTaken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    static func pass() {
        if waiting.isEmpty {
            isTaken = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
