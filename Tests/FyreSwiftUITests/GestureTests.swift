#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Moves the mouse over a page, and over the same gesture written in SwiftUI.
///
/// The app of the tests is never active. There, a gesture only gets a click with `allowsWindowActivationEvents`.
/// SwiftUI misses a long press if its time is over before the busy Mac gets to it. So it must not be too short.
@MainActor
@Suite("Gestures", .oneAtATime)
struct GestureTests {
    private static let size = CGSize(width: 200, height: 200)

    @Test("A gesture inside another one calls back like in SwiftUI")
    func sequenced() async throws {
        let style = "gesture(LongPressGesture(minimumDuration: 1).onEnded(pressed).sequenced(before: DragGesture().onEnded(rowMoved)))"
        var distance = 0.0
        let stock = await names { log in
            LongPressGesture(minimumDuration: 1).onEnded { _ in log("pressed") }
                .sequenced(before: DragGesture().onEnded {
                    distance = $0.translation.width
                    log("rowMoved")
                })
        } mouse: {
            await $0.drag()
        }
        #expect(stock == ["pressed", "rowMoved"])
        #expect(distance > 0)
        let events = try await events(of: style) { await $0.drag() }
        #expect(events.map(\.name) == stock)
        #expect(events.first { $0.name == "pressed" }?.detail.keys.sorted() == ["minimumDuration"])
        let moved = try #require(events.first { $0.name == "rowMoved" }?.detail)
        #expect(moved.keys.sorted() == ["location", "startLocation", "translation", "velocity"])
        #expect(moved["translation"] as? [String: Double] == ["width": distance, "height": 0])
    }

    @Test("Both of two gestures at the same time call back")
    func simultaneous() async throws {
        let style = """
        gesture(DragGesture().onChanged(moving).onEnded(moved).simultaneously(with: \
        LongPressGesture(minimumDuration: 1).onEnded(pressed)))
        """
        let stock = await names { log in
            DragGesture().onChanged { _ in log("moving") }.onEnded { _ in log("moved") }
                .simultaneously(with: LongPressGesture(minimumDuration: 1).onEnded { _ in log("pressed") })
        } mouse: {
            await $0.drag()
        }
        #expect(Set(stock) == ["pressed", "moving", "moved"])
        let events = try await events(of: style) { await $0.drag() }
        #expect(events.map(\.name) == stock)
    }

    @Test("Only the gesture that won calls back, and then the outer one, with the same detail as ever")
    func exclusive() async throws {
        let stock = await names { log in
            TapGesture(count: 2).onEnded { log("twice") }
                .exclusively(before: TapGesture().onEnded { log("once") })
                .onEnded { _ in log("either") }
        } mouse: {
            $0.click()
        }
        #expect(stock == ["once", "either"])
        let events = try await events(of: """
        gesture(TapGesture(count: 2).onEnded(twice).exclusively(before: TapGesture().onEnded(once)).onEnded(either))
        """) { $0.click() }
        #expect(events.map(\.name) == stock)
        #expect(events.first?.detail as? [String: Int] == ["count": 1])

        for inner in ["", ".onEnded(once)"] {
            let events = try await self.events(of: """
            gesture(TapGesture()\(inner).exclusively(before: LongPressGesture()).onEnded(either))
            """) { $0.click() }
            #expect(events.last?.detail["gesture"] as? String == "tap")
        }
    }

    @Test("Three gestures inside each other all call back")
    func nested() async throws {
        let stock = await names { log in
            TapGesture().onEnded { log("inner") }
                .simultaneously(with: TapGesture()).onEnded { _ in log("middle") }
                .simultaneously(with: TapGesture()).onEnded { _ in log("outer") }
        } mouse: {
            $0.click()
        }
        #expect(stock == ["inner", "middle", "outer"])
        let events = try await events(of: """
        gesture(TapGesture().onEnded(inner).simultaneously(with: TapGesture()).onEnded(middle)\
        .simultaneously(with: TapGesture()).onEnded(outer))
        """) { $0.click() }
        #expect(events.map(\.name) == stock)
    }

    /// The second gesture of each style tells when the first one is over, too.
    @Test("A gesture sends only the events that it names", arguments: [
        ("gesture(TapGesture()).simultaneousGesture(TapGesture().onEnded(tapped))", ["tapped"]),
        ("gesture(DragGesture()).simultaneousGesture(DragGesture().onEnded(moved))", ["moved"]),
        ("gesture(DragGesture().onChanged(moving)).simultaneousGesture(DragGesture().onEnded(moved))", ["moving", "moved"]),
        ("gesture(LongPressGesture(minimumDuration: 0)).simultaneousGesture(DragGesture().onEnded(moved))", ["moved"]),
        ("gesture(TapGesture().exclusively(before: LongPressGesture())).simultaneousGesture(TapGesture().onEnded(tapped))", ["tapped"]),
        ("gesture(LongPressGesture(minimumDuration: 0).sequenced(before: DragGesture().onEnded(moved)))", ["moved"]),
        ("gesture(DragGesture().simultaneously(with: DragGesture().onEnded(moved)))", ["moved"]),
    ])
    func onlyNamedEvents(style: String, expected: [String]) async throws {
        let events = try await events(of: style) {
            if style.contains("DragGesture") { await $0.drag(afterPress: false) } else { $0.click() }
        }
        #expect(Set(events.map(\.name)) == Set(expected))
    }

    // MARK: -

    /// What `gesture` logs, written in SwiftUI.
    private func names<G: Gesture>(
        _ gesture: (@escaping (String) -> Void) -> G,
        mouse: (Mouse) async -> Void
    ) async -> [String] {
        let log = Log()
        let window = HostedWindow(
            Color.blue.gesture(gesture { log.names.append($0) }).allowsWindowActivationEvents(),
            size: Self.size
        )
        #expect(await waitUntil { window.hasAppeared })
        await mouse(Mouse(window: window.window) { log.names.contains("pressed") })
        #expect(await waitUntilStill { log.names.isEmpty ? nil : log.names } != nil)
        window.close()
        return log.names
    }

    /// The events that a page sends.
    private func events(
        of style: String,
        mouse: (Mouse) async -> Void
    ) async throws -> [(name: String, detail: [String: Any])] {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "Color", attributes: ["name": "blue", "style": style]),
            ])),
        ])
        let window = HostedWindow(FyreView(session: session).allowsWindowActivationEvents(), size: Self.size)
        #expect(await waitUntilStill { session.geometry.layoutBox(for: 2) } != nil)
        await mouse(Mouse(window: window.window) {
            host.recordedInputs.contains {
                if case .customEvent(_, "pressed", _, _) = $0.event { true } else { false }
            }
        })
        #expect(await waitUntilStill { host.recordedInputs.isEmpty ? nil : host.recordedInputs.count } != nil)
        let events = try host.recordedInputs.compactMap { input -> (name: String, detail: [String: Any])? in
            guard case let .customEvent(2, name, detail?, _) = input.event else { return nil }
            let object = try JSONSerialization.jsonObject(with: Data(detail.utf8))
            return (name, object as? [String: Any] ?? [:])
        }
        window.close()
        await engine.shutdown()
        return events
    }

    private final class Log {
        var names: [String] = []
    }
}

/// Sends the events of a mouse to a window. The mouse of the computer does not move.
@MainActor
private struct Mouse {
    let window: NSWindow
    /// Whether the event `pressed` has arrived.
    let hasPressed: () -> Bool

    func click() {
        send(.leftMouseDown, x: 60)
        send(.leftMouseUp, x: 60)
    }

    /// Moves 60 points to the right, by default after a long press that sends `pressed`.
    func drag(afterPress: Bool = true) async {
        if afterPress { await waitUntilPressCanLast() }
        send(.leftMouseDown, x: 60)
        if afterPress { #expect(await waitUntil { hasPressed() }) }
        for x in [80.0, 100, 120] {
            send(.leftMouseDragged, x: x)
            await Task.yield()
        }
        send(.leftMouseUp, x: 120)
    }

    private func send(_ type: NSEvent.EventType, x: CGFloat) {
        let event = NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: x, y: 100),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        )
        if let event { window.sendEvent(event) }
    }
}
#endif
