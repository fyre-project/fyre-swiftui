import Foundation
import SwiftUI
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The helpers the other tests rely on, to pass on a busy machine and to leave each other alone.
@Suite("Test support", .oneAtATime)
@MainActor
struct TestSupportTests {
    @Test("waitUntil ends as soon as its condition holds")
    func waitEndsWithTheCondition() async {
        var isDone = false
        Task { isDone = true }
        #expect(await waitUntil { isDone })
    }

    @Test("waitUntil keeps going after the time has run out, until the awaited work has had its turns")
    func waitOutlastsAStarvedMainActor() async {
        var turns = 0
        Task {
            while turns < 100 {
                await Task.yield()
                turns += 1
            }
        }
        #expect(await waitUntil(timeout: .zero) { turns == 100 })
    }

    @Test("waitUntil gives up when nothing happens")
    func waitGivesUp() async {
        #expect(await waitUntil(timeout: .milliseconds(1), minimumChecks: 3) { false } == false)
    }

    @Test("waitUntil stops near its timeout when each check itself is slow")
    func waitStopsAtTimeoutWhenConditionIsSlow() async {
        var checks = 0
        let reached = await waitUntil(timeout: .milliseconds(60), minimumChecks: 200) {
            checks += 1
            // swiftlint:disable:next fixed_wait
            Thread.sleep(forTimeInterval: 0.015)
            return false
        }
        #expect(!reached)
        #expect(checks < 20)
    }

    @Test("waitUntil honors a slower pollInterval from the first check")
    func waitHonorsSlowerPollIntervalFromFirstCheck() async {
        var checks = 0
        let start = ContinuousClock.now
        let reached = await waitUntil(timeout: .seconds(5), minimumChecks: 10, pollInterval: .milliseconds(25)) {
            checks += 1
            return checks >= 5
        }
        #expect(reached)
        #expect(start.duration(to: .now) >= .milliseconds(75))
    }

    @Test("waitUntil keeps going after one stalled check when later checks are fast")
    func waitSurvivesOneStalledCheck() async {
        var stalled = false
        var turns = 0
        Task {
            while turns < 100 {
                await Task.yield()
                turns += 1
            }
        }
        let reached = await waitUntil(timeout: .milliseconds(50), minimumChecks: 200) {
            if !stalled {
                stalled = true
                // swiftlint:disable:next fixed_wait
                Thread.sleep(forTimeInterval: 0.08)
            }
            return turns == 100
        }
        #expect(reached)
    }

    @Test("Processor time leaves out the time a thread spends waiting")
    func processorTimeIgnoresWaiting() {
        // swiftlint:disable:next fixed_wait
        let idle = processorTime { Thread.sleep(forTimeInterval: 0.2) }
        #expect(idle < .milliseconds(100))

        var sum = 0.0
        let busy = processorTime {
            for number in 1...200_000 { sum += Double(number).squareRoot() }
        }
        #expect(sum > 0)
        #expect(busy > .zero)
    }

    @Test("A window can also open in a task that knows nothing of the test, such as one of the engine")
    func windowInAnotherTask() async {
        let isAllowed = await Task.detached { await OneAtATimeTrait.mayOpenWindows }.value
        #expect(isAllowed)
    }

    @Test("A test starts with fresh diagnostics and hears about warnings", arguments: 0..<2)
    func diagnosticsAreFresh(_: Int) async {
        let events = await captureDiagnostics {
            FyreDiagnostics.emit(code: .mod001, message: "Hello", dedupeKey: "hello")
        }
        #expect(events.map(\.code) == ["FYRE-MOD-001"])
    }

    @Test("ThermalPause returns at once when the device is cool or already past fair")
    func thermalPauseSkipsCoolAndSerious() async {
        let center = NotificationCenter()
        let cool = ThermalPause(thermalState: { .nominal }, notifications: center, limit: .seconds(10))
        let startCool = ContinuousClock.now
        #expect(await cool.waitIfWarm())
        #expect(startCool.duration(to: .now) < .seconds(2))

        let serious = ThermalPause(thermalState: { .serious }, notifications: center, limit: .seconds(10))
        let startSerious = ContinuousClock.now
        #expect(await !serious.waitIfWarm())
        #expect(startSerious.duration(to: .now) < .seconds(2))
    }

    @Test("ThermalPause waits while the device is fair, and resumes as soon as it cools")
    func thermalPauseWaitsUntilNominal() async {
        let center = NotificationCenter()
        let state = ThermalStateBox(.fair)
        let pause = ThermalPause(thermalState: { state.value }, notifications: center, limit: .seconds(10))
        var hasResumed = false
        let waiter = Task { @MainActor in
            let cooled = await pause.waitIfWarm()
            hasResumed = true
            return cooled
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(!hasResumed)

        // A notification while still warm does not end the pause.
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        for _ in 0..<10 { await Task.yield() }
        #expect(!hasResumed)

        state.value = .nominal
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(await waiter.value)
        #expect(hasResumed)
    }

    @Test("ThermalPause backs off after hitting its limit, and waits again once the device cools")
    func thermalPauseBacksOffAfterLimit() async {
        let center = NotificationCenter()
        let state = ThermalStateBox(.fair)
        let pause = ThermalPause(
            thermalState: { state.value },
            notifications: center,
            limit: .milliseconds(400),
            retryAfter: .seconds(60)
        )
        #expect(await !pause.waitIfWarm())

        // Still warm right after timing out: do not stall the next test.
        let skipped = ContinuousClock.now
        #expect(await !pause.waitIfWarm())
        #expect(skipped.duration(to: .now) < .milliseconds(200))

        // Once the device leaves fair, returning to fair waits again.
        state.value = .nominal
        #expect(await pause.waitIfWarm())
        state.value = .fair
        var hasResumed = false
        let waiter = Task { @MainActor in
            let cooled = await pause.waitIfWarm()
            hasResumed = true
            return cooled
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(!hasResumed)
        state.value = .nominal
        center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(await waiter.value)
    }

    #if os(macOS)
    @Test("What an engine saves in a test goes into a folder of this test run, and not into those of the user")
    func filesOfTheUserStayAsTheyAre() throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let temporary = FileManager.default.temporaryDirectory.path
        for folder in [try #require(engine.lifecycleTemplates.cacheDirectory), URL.cachesDirectory] {
            #expect(folder.path.hasPrefix(temporary), "\(folder.path)")
        }
    }

    @Test("No test reaches a pasteboard that all apps share, so what the user has copied stays there")
    func pasteboardsOfTheUserStayAsTheyAre() {
        for name in [.general, .drag, .find, .font, .ruler] as [NSPasteboard.Name] {
            #expect(NSPasteboard(name: name).name != name)
        }
        let own = NSPasteboard.general.name
        #expect(own != .general)
        let clipboard = Clipboard()
        #expect(![own, .general].contains(NSPasteboard.general.name))
        clipboard.close()
        #expect(NSPasteboard.general.name == own)
    }

    @Test("A hosted window appears, redraws, and receives clicks without a pumped run loop")
    func hostedWindowIsLive() async {
        let model = ClickModel()
        let window = HostedWindow(ClickProbe(model: model), size: CGSize(width: 200, height: 120))
        defer { window.close() }

        #expect(await waitUntil { window.hasAppeared && model.buttonFrame.height > 0 })

        window.click(global: model.buttonFrame)
        #expect(await waitUntil { model.clicks == 1 && model.drawnClicks == 1 })

        window.click(content: CGRect(x: 0, y: 0, width: 200, height: 60))
        #expect(await waitUntil { model.clicks == 2 && model.drawnClicks == 2 })
    }

    @Test("A hosted window draws in sRGB, whatever display is connected")
    func hostedWindowDrawsInSRGB() throws {
        let size = CGSize(width: 40, height: 40)
        for (color, rgb) in [
            (SwiftUI.Color(red: 0, green: 1, blue: 0), (UInt8(0), UInt8(255), UInt8(0))),
            (SwiftUI.Color(red: 0, green: 0, blue: 1), (UInt8(0), UInt8(0), UInt8(255))),
        ] {
            let hosted = HostedWindow(color, size: size)
            defer { hosted.close() }
            #expect(hosted.window.colorSpace == .sRGB)
            let drawing = try #require(hosted.draw())
            #expect(drawing.part(ofRowAt: 20, red: rgb.0, green: rgb.1, blue: rgb.2) == 0...size.width)
        }
    }

    @Test("A hosted window ends attached sheets when it closes")
    func hostedWindowClosesAttachedSheets() async {
        let hosted = HostedWindow(
            SwiftUI.Color.white.sheet(isPresented: .constant(true)) {
                SwiftUI.Text("Sheet").frame(width: 120, height: 80)
                    .sheet(isPresented: .constant(true)) {
                        SwiftUI.Text("Nested").frame(width: 80, height: 60)
                    }
            },
            size: CGSize(width: 200, height: 150)
        )
        #expect(await waitUntil { hosted.window.attachedSheet?.attachedSheet != nil })
        let outer = hosted.window.attachedSheet
        let inner = outer?.attachedSheet
        hosted.close()
        #expect(hosted.window.attachedSheet == nil)
        #expect(outer?.attachedSheet == nil)
        #expect(inner?.sheetParent == nil)
    }

    @Test("Nobody sees a window of a test, whatever AppKit does with it")
    func windowsAreInvisible() async throws {
        let hosted = HostedWindow(SwiftUI.Color.red, size: CGSize(width: 40, height: 40))
        defer { hosted.close() }
        let menu = NSWindow(contentRect: hosted.window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        menu.isReleasedWhenClosed = false
        menu.alphaValue = 1
        menu.level = .popUpMenu
        menu.orderFront(nil)
        defer { menu.orderOut(nil) }

        func windowsOnScreen() -> [[String: Any]] {
            let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
            return (all ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }
        }
        #expect(await waitUntil { windowsOnScreen().count >= 2 })
        for window in windowsOnScreen() {
            #expect(window[kCGWindowAlpha as String] as? Double == 0)
            #expect(try #require(window[kCGWindowLayer as String] as? Int32) < CGWindowLevelForKey(.desktopWindow))
        }
    }

    @Test("A test that leaves a window open fails, and the window closes")
    func windowIsLeftOpen() async throws {
        let test = try #require(Test.current)
        let trait: OneAtATimeTrait = .oneAtATime
        try await withKnownIssue {
            try await trait.provideScope(for: test, testCase: Test.Case.current) { @MainActor in
                _ = HostedWindow(SwiftUI.Color.red, size: CGSize(width: 40, height: 50))
            }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("InvisibleWindow (40 x ") }
        }
        let hasWindow = NSApplication.shared.windows.contains { $0.isVisible }
        #expect(!hasWindow)
    }

    @Test("Events that a test leaves behind do not stay for the next one")
    func eventsAreLeftBehind() async throws {
        let test = try #require(Test.current)
        let trait: OneAtATimeTrait = .oneAtATime
        func waitingEvent() -> NSEvent? {
            NSApplication.shared.nextEvent(matching: .applicationDefined, until: nil, inMode: .default, dequeue: false)
        }
        try await trait.provideScope(for: test, testCase: Test.Case.current) { @MainActor in
            let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
            )
            NSApplication.shared.postEvent(try #require(event), atStart: false)
            #expect(waitingEvent() != nil)
        }
        #expect(waitingEvent() == nil)
    }
    #endif
}

/// Without the trait, the tests of this suite and those of ``SecondTurnTests`` would meet in the ``Room``.
@Suite("One at a time: first suite", .oneAtATime)
@MainActor
struct FirstTurnTests {
    @Test("Nobody else is in the room", arguments: 0..<3)
    func isAlone(_: Int) async {
        #expect(await Room.stayAlone())
    }
}

@Suite("One at a time: second suite", .oneAtATime)
@MainActor
struct SecondTurnTests {
    @Test("Nobody else is in the room", arguments: 0..<3)
    func isAlone(_: Int) async {
        #expect(await Room.stayAlone())
    }
}

@MainActor
private final class ThermalStateBox {
    var value: ProcessInfo.ThermalState

    init(_ value: ProcessInfo.ThermalState) { self.value = value }
}

/// A place where tests that run at the same time meet.
@MainActor
private enum Room {
    private static var visitors = 0

    /// Stays long enough for others to come in too, and returns whether nobody did.
    static func stayAlone() async -> Bool {
        visitors += 1
        defer { visitors -= 1 }
        for _ in 0..<500 {
            guard visitors == 1 else { return false }
            await Task.yield()
        }
        return true
    }
}

#if os(macOS)
@Observable
@MainActor
private final class ClickModel {
    var clicks = 0
    @ObservationIgnored var drawnClicks = 0
    @ObservationIgnored var buttonFrame: CGRect = .zero
}

/// A button over the top half of the window, so a click that lands too low misses it.
private struct ClickProbe: View {
    let model: ClickModel

    var body: some View {
        SwiftUI.VStack(spacing: 0) {
            SwiftUI.Button {
                model.clicks += 1
            } label: {
                SwiftUI.Text("\(model.clicks)").frame(width: 200, height: 60).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.buttonFrame = $0 }
            SwiftUI.Color.clear.frame(height: 60)
        }
        .onChange(of: model.clicks, initial: true) { model.drawnClicks = model.clicks }
    }
}
#endif
