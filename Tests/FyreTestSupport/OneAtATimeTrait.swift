import FyreSwiftUI
import Testing

/// Runs the tests of a suite one by one, and never at the same time as another suite with this trait.
///
/// Every suite that tests `FyreSwiftUI` needs it. Such tests run on the main actor, so running them side by
/// side saves no time. They also share the screen, the keyboard focus and `FyreDiagnostics`, so side by side
/// they would disturb each other. Each test starts with fresh diagnostics: nothing has been reported yet,
/// nobody listens, and warnings count in release builds too.
public struct OneAtATimeTrait: SuiteTrait, TestTrait, TestScoping {
    @TaskLocal private static var hasTurn = false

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
        #endif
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
                try await function()
            }
        }
    }

    static func requireTurn() {
        precondition(hasTurn, "The suite of a test that creates a HostedWindow needs the .oneAtATime trait")
    }
}

extension Trait where Self == OneAtATimeTrait {
    /// Runs the tests of this suite one by one, and never at the same time as another suite with this trait.
    public static var oneAtATime: Self { Self() }
}

/// The suites wait here for their turn, first come, first served.
@MainActor
private enum Turn {
    private static var isTaken = false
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
