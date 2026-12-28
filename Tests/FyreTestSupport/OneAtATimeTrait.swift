#if os(macOS)
import AppKit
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
