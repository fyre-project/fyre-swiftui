import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// The actions of SwiftUI's modifiers and views, which a page hears as events (#309).
@MainActor
@Suite("Events of actions", .oneAtATime)
struct ActionTests {
    #if os(macOS)
    /// The names of the events that the page has heard from modifiers.
    private static func names(_ page: ControlPage) -> [String] {
        page.heard.compactMap { if case .customEvent(_, let name, _, _) = $0 { name } else { nil } }
    }

    /// As the user does it. The double action of the table alone does not say which row was clicked.
    private static func doubleClick(row: Int, of table: NSTableView) {
        let frame = table.convert(table.rect(ofRow: row), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: frame.midX, y: frame.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: table.window?.windowNumber ?? 0,
                context: nil, eventNumber: 1, clickCount: 2, pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        let letGo: @MainActor () -> Void = { event(.leftMouseUp).map { NSApplication.shared.postEvent($0, atStart: false) } }
        // The table waits until the button goes up. Sometimes nobody has that event any more, so it comes again until the table has it.
        let release = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated(letGo) }
        RunLoop.main.add(release, forMode: .common)
        RunLoop.main.add(release, forMode: .eventTracking)
        release.fire()
        event(.leftMouseDown).map(table.mouseDown)
        release.invalidate()
        NSApplication.shared.discardEvents(matching: .leftMouseUp, before: nil)
    }

    @Test("A sheet tells the page once that it has gone, after `dismiss` if the user has closed it")
    func sheet() async throws {
        let page = try await ControlPage(
            """
            <VStack open="false" style="sheet(isPresented: attr(open), content: :content, onDismiss: closed)">
                <Text>Page</Text>
                <Text template="content">Sheet</Text>
            </VStack>
            """,
            element: "VStack"
        )
        let window = page.window.window
        func open() async {
            page.set("open", "true")
            #expect(await waitUntil { window.attachedSheet != nil })
        }
        /// Closes it, and waits until the page has heard `count` events.
        func close(hearing count: Int, by closing: () -> Void) async {
            closing()
            #expect(await waitUntil { window.attachedSheet == nil && Self.names(page).count >= count })
        }
        await open()
        await close(hearing: 1) { page.set("open", "false") }
        await open()
        await close(hearing: 3) { window.attachedSheet?.cancelOperation(nil) }
        // The page takes the sheet back, as it does after `dismiss`. An event too many would come before the next one.
        page.set("open", "false")
        await open()
        await close(hearing: 4) { page.set("open", "false") }
        #expect(Self.names(page) == ["closed", "dismiss", "closed", "closed"])
        await page.close()
    }

    @Test("A long press tells the page while the user presses, which is no tap")
    func pressing() async throws {
        // The app of the tests is never active. Without the last modifier, a press would only activate the window.
        let style = "frame(width: 200, height: 100).contentShape(.rect)"
            + ".onLongPressGesture(onPressingChanged: pressing).allowsWindowActivationEvents()"
        let page = try await ControlPage("<Text style=\"\(style)\">Hold</Text>", element: "Text")
        let window = page.window.window
        func pressings() -> [String] {
            page.heard.compactMap { event in
                guard case .customEvent(_, "pressing", let detail, let isFromUser) = event else { return nil }
                return "\(detail ?? "") \(isFromUser)"
            }
        }
        /// Presses or lets go of the mouse button in the middle of the page.
        func mouse(_ type: NSEvent.EventType) {
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 200, y: 150), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            )
            .map(window.sendEvent)
        }
        mouse(.leftMouseDown)
        #expect(await waitUntil { !pressings().isEmpty })
        mouse(.leftMouseUp)
        #expect(await waitUntil { pressings().count >= 2 })
        #expect(pressings() == [#"{"isPressing":true} false"#, #"{"isPressing":false} false"#])
        await page.close()
    }

    @Test("A click of a menu with a primary action reaches the page")
    func menu() async throws {
        let page = try await ControlPage(
            #"<Menu primaryAction=""><Text template="label">Add</Text><Button>Other</Button></Menu>"#, element: "Menu"
        )
        let add = page.window.accessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") && $0.label == "Add" }
        // The segment presses the button, but says that it does not.
        _ = try #require(add).press()
        #expect(await waitUntil { page.heard.contains { if case .activate(page.node.id) = $0 { true } else { false } } })
        await page.close()
    }

    @Test("The primary action of a list tells the page the selected rows, in the order of the list")
    func openedRows() async throws {
        let page = try await ControlPage(
            """
            <List selection="[]" style="contextMenu(menu: :items, primaryAction: opened)">
                <Text id="b">b</Text>
                <Text id="a">a</Text>
                <Button template="items">Open</Button>
            </List>
            """,
            element: "List"
        )
        let table = try #require(page.view(NSTableView.self))
        #expect(await waitUntil { table.numberOfRows >= 2 })
        table.selectAll(nil)
        #expect(await waitUntil { page.node.controlState == .selection(values: ["b", "a"]) })
        Self.doubleClick(row: 1, of: table)
        #expect(await waitUntil { Self.names(page).contains("opened") })
        let details = page.heard.compactMap { event -> String? in
            guard case .customEvent(_, "opened", let detail, let isFromUser) = event else { return nil }
            return "\(detail ?? "") \(isFromUser)"
        }
        #expect(details == [#"{"selection":["b","a"]} true"#])
        await page.close()
    }

    @Test("A page hears that the user has cut what `cuttable` offers")
    func cut() async throws {
        let page = try await FilePage(
            #"<Text style='frame(width: 300, height: 200).focusable().cuttable(["Ada"], action: removed)'>Here</Text>"#
        )
        let clipboard = Clipboard()
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.cut(_:))))
        let event = try #require(await page.event("removed"))
        #expect(event.isFromUser && event.json == "{}")
        #expect(clipboard.text == ["Ada"])
        await page.close()
    }
    #endif

    #if os(iOS)
    private final class Heard: Sendable {
        let names = Mutex<[String]>([])
        /// Whether each edit of a control was the last one.
        let edits = Mutex<[Bool]>([])
    }

    /// The first stepper in this view.
    private static func stepper(in view: UIView) -> UIStepper? {
        if let stepper = view as? UIStepper { return stepper }
        for subview in view.subviews {
            if let stepper = stepper(in: subview) { return stepper }
        }
        return nil
    }

    /// What the system sends while the user holds a button of a stepper for two steps.
    private static func hold(_ stepper: UIStepper) {
        stepper.sendActions(for: .touchDown)
        for _ in 1...2 {
            stepper.value += 1
            stepper.sendActions(for: .valueChanged)
        }
        stepper.sendActions(for: .touchUpInside)
    }

    @Test("A stepper sends `input` for each step while the user holds it, and `change` when the user lets go")
    func held() async throws {
        var holds: [Bool] = []
        let stock = HostedWindow(
            SwiftUI.Stepper("Count", value: .constant(1), onEditingChanged: { holds.append($0) }),
            size: CGSize(width: 390, height: 700)
        )
        #expect(await waitUntil { stock.hasAppeared })
        Self.hold(try #require(Self.stepper(in: stock.hosting.view)))
        #expect(await waitUntil { holds == [true, false] }, "SwiftUI does not say when it is held: \(holds)")
        stock.close()

        let host = LocalVMLMockHost()
        let heard = Heard()
        host.registerRoute("/", vml: #"<Stepper value="1">Count</Stepper>"#)
        host.onInput { [heard] _, _, event in
            if case .editControl(_, _, _, let isFinal) = event { heard.edits.withLock { $0.append(isFinal) } }
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 700))
        #expect(await waitUntil { window.hasAppeared && Self.stepper(in: window.hosting.view) != nil })
        Self.hold(try #require(Self.stepper(in: window.hosting.view)))
        #expect(await waitUntil { heard.edits.withLock { $0.count } >= 3 })
        #expect(heard.edits.withLock { $0 } == [false, false, true])
        window.close()
        await engine.shutdown()
    }

    @Test("A sheet and a full-screen cover tell the page once that they have gone", arguments: ["sheet", "fullScreenCover"])
    func dismissal(modifier: String) async throws {
        let host = LocalVMLMockHost()
        let heard = Heard()
        host.registerRoute("/", vml: """
        <VStack id="opener" open="false" style="\(modifier)(isPresented: attr(open), content: :content, onDismiss: closed)">
            <Text>Page</Text>
            <Text template="content">Cover</Text>
        </VStack>
        """)
        host.onInput { [heard] _, _, event in
            if case .customEvent(_, let name, _, _) = event { heard.names.withLock { $0.append(name) } }
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let node = try #require(session.store.root?.descendant(withID: "opener"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 390, height: 700))
        #expect(await waitUntil { window.hasAppeared })
        func open(_ value: Bool) {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "open", value: "\(value)")])
        }
        // An event too many of one round would come before the events of the next ones.
        for round in 1...3 {
            open(true)
            #expect(await waitUntil { window.hosting.presentedViewController != nil })
            open(false)
            #expect(await waitUntil { window.hosting.presentedViewController == nil && heard.names.withLock { $0.count } >= round })
        }
        #expect(heard.names.withLock { $0 } == ["closed", "closed", "closed"])
        window.close()
        await engine.shutdown()
    }
    #endif
}
