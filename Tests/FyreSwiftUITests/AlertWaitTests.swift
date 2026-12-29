import Foundation
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// On a watch, the system does not say when an alert or a sheet has finished opening.
/// A slow watch or busy simulator can need more than one second, and a stall on the main thread must not use up the wait.
@MainActor
@Suite("Watch alert and sheet wait", .oneAtATime)
struct AlertWaitTests {
    @Test("On a slow watch, a sheet opened with an alert waits past one second before it opens")
    func sheetWaitsPastOneSecondForAlert() async throws {
        let (engine, session) = try await makeSession()
        var clock = ContinuousClock.now
        let alerts = FyreAlerts(session: session, strategy: .watch, now: { clock })
        let alert = FyreAlerts.Opening()
        let sheet = FyreAlerts.Opening()

        // Both asked for in the same turn: the alert opens first and the sheet waits.
        #expect(alerts.allows(alert, as: .alert, isSecond: false))
        #expect(!alerts.allows(sheet, as: .modal, isSecond: true))
        await Task.yield()

        // Advance smoothly in 50 ms steps past the old 1-second limit: a slow watch can still be presenting the alert.
        for step in 1...40 {
            clock += .milliseconds(50)
            let allowed = alerts.allows(sheet, as: .modal, isSecond: true)
            #expect(!allowed, "Sheet was released too early at \(step * 50) ms")
        }

        // Advance to the full watch wait (3 seconds): now the sheet is allowed through.
        for _ in 41...59 {
            clock += .milliseconds(50)
            #expect(!alerts.allows(sheet, as: .modal, isSecond: true))
        }
        clock += .milliseconds(50)
        #expect(alerts.allows(sheet, as: .modal, isSecond: true))
        await engine.shutdown()
    }

    @Test("On a slow watch, an alert opened while a sheet still opens also waits past one second")
    func alertWaitsPastOneSecondForSheet() async throws {
        let (engine, session) = try await makeSession()
        var clock = ContinuousClock.now
        let alerts = FyreAlerts(session: session, strategy: .watch, now: { clock })
        let sheet = FyreAlerts.Opening()
        let alert = FyreAlerts.Opening()

        #expect(alerts.allows(sheet, as: .modal, isSecond: false))
        await Task.yield()
        #expect(!alerts.allows(alert, as: .alert, isSecond: false))

        for step in 1...40 {
            clock += .milliseconds(50)
            let allowed = alerts.allows(alert, as: .alert, isSecond: false)
            #expect(!allowed, "Alert was released too early at \(step * 50) ms")
        }

        for _ in 41...59 {
            clock += .milliseconds(50)
            #expect(!alerts.allows(alert, as: .alert, isSecond: false))
        }
        clock += .milliseconds(50)
        #expect(alerts.allows(alert, as: .alert, isSecond: false))
        await engine.shutdown()
    }

    @Test("A long stall on the main thread does not expire the watch wait in one step")
    func stallDoesNotExpireWatchWait() async throws {
        let (engine, session) = try await makeSession()
        var clock = ContinuousClock.now
        let alerts = FyreAlerts(session: session, strategy: .watch, now: { clock })
        let alert = FyreAlerts.Opening()
        let sheet = FyreAlerts.Opening()

        #expect(alerts.allows(alert, as: .alert, isSecond: false))
        #expect(!alerts.allows(sheet, as: .modal, isSecond: true))
        await Task.yield()

        // A single 4-second freeze (main-thread stall or wrist-down suspension) must not consume the whole wait.
        clock += .seconds(4)
        #expect(!alerts.allows(sheet, as: .modal, isSecond: true))

        // After enough active ticks (2.9s more), the sheet is allowed.
        for step in 1...57 {
            clock += .milliseconds(50)
            let allowed = alerts.allows(sheet, as: .modal, isSecond: true)
            #expect(!allowed, "Sheet was released too early after stall at \(step * 50) ms active time")
        }
        clock += .milliseconds(50)
        #expect(alerts.allows(sheet, as: .modal, isSecond: true))
        await engine.shutdown()
    }

    @Test("Once the watch wait finishes, waiting views hear about it and later presentations open immediately")
    func notifiesAndClearsAfterWatchWait() async throws {
        let (engine, session) = try await makeSession()
        var clock = ContinuousClock.now
        let alerts = FyreAlerts(session: session, strategy: .watch, now: { clock })
        let alert = FyreAlerts.Opening()
        let sheet = FyreAlerts.Opening()

        #expect(alerts.allows(alert, as: .alert, isSecond: false))
        #expect(!alerts.allows(sheet, as: .modal, isSecond: true))
        await Task.yield()

        for _ in 1...59 {
            clock += .milliseconds(50)
            #expect(!alerts.allows(sheet, as: .modal, isSecond: true))
        }
        let notified = Mutex(false)
        let wasAllowedBeforeLastStep = withObservationTracking {
            alerts.allows(sheet, as: .modal, isSecond: true)
        } onChange: {
            notified.withLock { $0 = true }
        }
        #expect(!wasAllowedBeforeLastStep)
        clock += .milliseconds(50)
        #expect(await waitUntil { notified.withLock { $0 } })
        #expect(alerts.allows(sheet, as: .modal, isSecond: true))
        await engine.shutdown()
    }

    #if os(macOS)
    @Test("On macOS, alerts and sheets are allowed immediately without waiting")
    func macOSAllowsImmediately() async throws {
        let (engine, session) = try await makeSession()
        let alerts = FyreAlerts(session: session)
        #expect(alerts.allows(FyreAlerts.Opening(), as: .alert, isSecond: false))
        #expect(alerts.allows(FyreAlerts.Opening(), as: .modal, isSecond: true))
        await engine.shutdown()
    }
    #endif

    private func makeSession() async throws -> (FyreEngine, FyreTabSession) {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Page</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/")!)
        return (engine, session)
    }
}
