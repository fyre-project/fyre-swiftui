#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What a page hears from the forms of the input modifiers, next to the same view written in SwiftUI.
@MainActor
@Suite("Forms of input modifiers", .oneAtATime)
struct InputFormTests {
    private static let size = CGSize(width: 200, height: 200)

    // MARK: - Keys

    enum Keys: CaseIterable {
        case oneKey, keys, digits, ownCharacters, every, everyPhase

        var style: String {
            switch self {
            case .oneKey: #"onKeyPress("j", phases: .all, action: heard)"#
            case .keys: "onKeyPress(keys: [.delete, .upArrow], action: heard)"
            case .digits: "onKeyPress(characters: .decimalDigits, action: heard)"
            case .ownCharacters: #"onKeyPress(characters: CharacterSet(charactersIn: "-j"), phases: .up, action: heard)"#
            case .every: "onKeyPress(action: heard)"
            case .everyPhase: "onKeyPress(phases: .all, action: heard)"
            }
        }

        @MainActor
        func stock(_ view: some View, heard: @escaping (KeyPress) -> KeyPress.Result) -> AnyView {
            switch self {
            case .oneKey: AnyView(view.onKeyPress("j", phases: .all, action: heard))
            case .keys: AnyView(view.onKeyPress(keys: [.delete, .upArrow], action: heard))
            case .digits: AnyView(view.onKeyPress(characters: .decimalDigits, action: heard))
            case .ownCharacters:
                AnyView(view.onKeyPress(characters: CharacterSet(charactersIn: "-j"), phases: .up, action: heard))
            case .every: AnyView(view.onKeyPress(action: heard))
            case .everyPhase: AnyView(view.onKeyPress(phases: .all, action: heard))
            }
        }
    }

    @Test("A page hears the keys, and the field loses them, as with the same onKeyPress in SwiftUI", arguments: Keys.allCases)
    func keys(form: Keys) async throws {
        let log = Log()
        let stock = HostedWindow(
            StockEditor(form: form) { press in
                log.lines.append(Self.line(press))
                return .handled
            },
            size: Self.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        try await pressKeys(in: stock)
        #expect(await waitUntilStill { log.lines } != nil)
        let stockText = try #require(stock.view(NSTextView.self)).string
        stock.close()
        #expect(!log.lines.isEmpty)

        let page = try await Page("TextEditor", style: form.style)
        try await pressKeys(in: page.window)
        let events = try await page.events()
        #expect(events.map { Self.line($0.detail) } == log.lines)
        #expect(events.allSatisfy { $0.name == "heard" })
        #expect(page.window.view(NSTextView.self)?.string == stockText)
        await page.close()
    }

    /// Types into the text view: a letter with and without Shift, a digit that repeats, Delete, the up arrow and a minus.
    private func pressKeys<Content: View>(in window: HostedWindow<Content>) async throws {
        #expect(await waitUntil { window.view(NSTextView.self) != nil })
        let editor = try #require(window.view(NSTextView.self))
        #expect(window.window.makeFirstResponder(editor))
        // What a key types, where it is, the modifiers, and whether it is held until it repeats.
        let keys: [(String, Int, NSEvent.ModifierFlags, Bool)] = [
            ("j", 38, [], false), ("J", 38, .shift, false), ("1", 18, [], true), ("\u{7F}", 51, [], false),
            ("\u{F700}", 126, [.function, .numericPad], false), ("-", 27, [], false),
        ]
        for (characters, keyCode, modifiers, repeats) in keys {
            send(.keyDown, characters, keyCode: keyCode, modifiers: modifiers, to: window.window)
            if repeats { send(.keyDown, characters, keyCode: keyCode, modifiers: modifiers, isRepeat: true, to: window.window) }
            send(.keyUp, characters, keyCode: keyCode, modifiers: modifiers, to: window.window)
        }
    }

    private func send(
        _ type: NSEvent.EventType,
        _ characters: String,
        keyCode: Int,
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false,
        to window: NSWindow
    ) {
        let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters.lowercased(), isARepeat: isRepeat, keyCode: UInt16(keyCode)
        )
        if let event { window.sendEvent(event) }
    }

    /// A key press as a page hears it: the name of the key, what it typed, the phase and the modifiers.
    private static func line(_ press: KeyPress) -> String {
        // The delete key of a Mac types DEL, which is not `KeyEquivalent.delete`.
        let names: [KeyEquivalent: String] = [
            .return: "return", .tab: "tab", .space: "space", .delete: "delete", "\u{7F}": "delete", .upArrow: "upArrow",
        ]
        let phase = press.phase == .down ? "down" : press.phase == .up ? "up" : "repeat"
        let all: [(EventModifiers, String)] = [
            (.capsLock, "capsLock"), (.shift, "shift"), (.control, "control"), (.option, "option"),
            (.command, "command"), (.numericPad, "numericPad"),
        ]
        let held = all.filter { press.modifiers.contains($0.0) }.map(\.1)
        return [names[press.key] ?? String(press.key.character), press.characters, phase, held.joined(separator: "+")]
            .joined(separator: " ")
    }

    private static func line(_ detail: [String: Any]) -> String {
        [
            detail["key"] as? String, detail["characters"] as? String, detail["phase"] as? String,
            (detail["modifiers"] as? [String])?.joined(separator: "+"),
        ].map { $0 ?? "?" }.joined(separator: " ")
    }

    private struct StockEditor: View {
        let form: Keys
        let heard: (KeyPress) -> KeyPress.Result
        @State var text = ""

        var body: some View {
            form.stock(SwiftUI.TextEditor(text: $text), heard: heard)
        }
    }

    // MARK: - The focus

    @Test("A click gives a view the keyboard focus as far as its interactions allow", arguments: [
        ("focusable(interactions: .activate)", FocusInteractions.activate),
        ("focusable(interactions: .edit)", FocusInteractions.edit),
        ("focusable(interactions: .automatic)", FocusInteractions.automatic),
    ])
    func focusInteractions(style: String, interactions: FocusInteractions) async throws {
        var heard = 0
        let stock = HostedWindow(
            Color.blue.focusable(interactions: interactions).onKeyPress(phases: .down) { _ in
                heard += 1
                return .handled
            },
            size: Self.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        await clickAndType(in: stock)
        stock.close()
        // Only with `activate` does a click not give the focus.
        #expect(heard > 0 || interactions == .activate)

        let page = try await Page("Color", style: "\(style).onKeyPress(phases: .down, action: heard)", name: "blue")
        await clickAndType(in: page.window)
        #expect(try await page.events().count == heard)
        await page.close()
    }

    private func clickAndType<Content: View>(in window: HostedWindow<Content>) async {
        window.click(content: CGRect(x: 100, y: 100, width: 0, height: 0))
        // The focus can move in a later turn.
        _ = await waitUntilStill { window.window.firstResponder.map(ObjectIdentifier.init) }
        send(.keyDown, "a", keyCode: 0, to: window.window)
        send(.keyUp, "a", keyCode: 0, to: window.window)
        _ = await waitUntilStill { window.window.firstResponder.map(ObjectIdentifier.init) }
    }

    // MARK: - Where the pointer was

    /// A space that a page can name. `board` is one that it has named itself.
    enum Space: CaseIterable {
        case local, global, board

        var written: String { self == .board ? #".named("board")"# : ".\(self)" }
    }

    /// The padding around the view of the tests, and the name of the space around the padding.
    private static let board = #".padding(.leading, 20).padding(.top, 30).coordinateSpace(.named("board"))"#

    @Test("A tap says where it was, in the space that the page names", arguments: Space.allCases)
    func tapPlace(space: Space) async throws {
        let expected: CGPoint
        switch space {
        case .local: expected = try await stockTap(.local)
        case .global: expected = try await stockTap(.global)
        case .board: expected = try await stockTap(.named("board"))
        }
        let style = "onTapGesture(coordinateSpace: \(space.written), perform: placed)" + Self.board
        let page = try await Page("Color", style: style, name: "blue")
        page.window.click(content: Self.point)
        #expect(await waitUntil { !page.recorded.isEmpty })
        let event = try #require(try await page.events().first)
        #expect(event.name == "placed")
        #expect(event.detail["count"] as? Int == 1)
        #expect(event.detail["location"] as? [String: Double] == ["x": Double(expected.x), "y": Double(expected.y)])
        await page.close()
    }

    @Test("The pointer says where it is, in the space that the page names", arguments: Space.allCases)
    func hoverPlace(space: Space) async throws {
        let expected: CGPoint
        switch space {
        case .local: expected = try await stockHover(.local)
        case .global: expected = try await stockHover(.global)
        case .board: expected = try await stockHover(.named("board"))
        }
        let style = "onContinuousHover(coordinateSpace: \(space.written), perform: hovered)" + Self.board
        let page = try await Page("Color", style: style, name: "blue")
        page.window.movePointer(to: Self.point.origin)
        #expect(await waitUntil { !page.recorded.isEmpty })
        let event = try #require(try await page.events().first)
        let rounded = ["x": Double(expected.x.rounded()), "y": Double(expected.y.rounded())]
        #expect(event.detail["location"] as? [String: Double] == rounded)
        await page.close()
    }

    /// Where the tests click, and where they put the pointer.
    private static let point = CGRect(x: 80, y: 90, width: 0, height: 0)

    private func stockTap(_ space: some CoordinateSpaceProtocol) async throws -> CGPoint {
        var place: CGPoint?
        let window = HostedWindow(
            Color.blue
                .onTapGesture(coordinateSpace: space) { place = $0 }
                .padding(.leading, 20).padding(.top, 30)
                .coordinateSpace(.named("board"))
                .allowsWindowActivationEvents(),
            size: Self.size
        )
        #expect(await waitUntil { window.hasAppeared })
        window.click(content: Self.point)
        #expect(await waitUntil { place != nil })
        window.close()
        return try #require(place)
    }

    private func stockHover(_ space: some CoordinateSpaceProtocol) async throws -> CGPoint {
        var place: CGPoint?
        let window = HostedWindow(
            Color.blue
                .onContinuousHover(coordinateSpace: space) { if case .active(let point) = $0 { place = point } }
                .padding(.leading, 20).padding(.top, 30)
                .coordinateSpace(.named("board")),
            size: Self.size
        )
        #expect(await waitUntil { window.hasAppeared })
        window.movePointer(to: Self.point.origin)
        #expect(await waitUntil { place != nil })
        window.close()
        return try #require(place)
    }

    // MARK: - What made the gesture

    @Test("A tap with a pointer answers the gestures that take a pointer", arguments: [
        ("pointer", GestureInputKindsName.pointer), ("pencil", GestureInputKindsName.pencil),
    ])
    func tapInputKinds(name: String, kind: GestureInputKindsName) async throws {
        guard #available(macOS 27, *) else { return }
        var names: [String] = []
        let stock = HostedWindow(
            Color.blue
                .onTapGesture(inputKinds: kind.kinds) { _ in names.append("placed") }
                .simultaneousGesture(TapGesture().onEnded { names.append("clicked") })
                .allowsWindowActivationEvents(),
            size: Self.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        stock.click(content: CGRect(x: 100, y: 100, width: 0, height: 0))
        #expect(await waitUntil { names.contains("clicked") })
        #expect(await waitUntilStill { names } != nil)
        stock.close()
        #expect(names.contains("placed") == (kind == .pointer))

        let style = "onTapGesture(inputKinds: .\(name), perform: placed).simultaneousGesture(TapGesture().onEnded(clicked))"
        let page = try await Page("Color", style: style, name: "blue")
        page.window.click(content: CGRect(x: 100, y: 100, width: 0, height: 0))
        #expect(await waitUntil { page.recorded.contains("clicked") })
        #expect(try await page.events().map(\.name) == names)
        await page.close()
    }

    @Test("A long press with a pointer answers the gestures that take a pointer", arguments: [
        ("pointer", GestureInputKindsName.pointer), ("pencil", GestureInputKindsName.pencil),
    ])
    func longPressInputKinds(name: String, kind: GestureInputKindsName) async throws {
        guard #available(macOS 27, *) else { return }
        var names: [String] = []
        let stock = HostedWindow(
            Color.blue
                .onLongPressGesture(inputKinds: kind.kinds) { names.append("held") }
                .simultaneousGesture(LongPressGesture(minimumDuration: 1.5).onEnded { _ in names.append("late") })
                .allowsWindowActivationEvents(),
            size: Self.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        let isHeld = await hold(in: stock.window) { names.contains("late") }
        #expect(isHeld)
        #expect(await waitUntilStill { names } != nil)
        stock.close()
        #expect(names.contains("held") == (kind == .pointer))

        let style = """
        onLongPressGesture(inputKinds: .\(name), perform: held)\
        .simultaneousGesture(LongPressGesture(minimumDuration: 1.5).onEnded(late))
        """
        let page = try await Page("Color", style: style, name: "blue")
        let isHeldOnPage = await hold(in: page.window.window) { page.recorded.contains("late") }
        #expect(isHeldOnPage)
        #expect(try await page.events().map(\.name) == names)
        await page.close()
    }

    @Test("A click of a test does not end a long press that comes after it in another window")
    func longPressAfterClick() async {
        var isClicked = false
        var isHeld = false
        let first = HostedWindow(Color.blue.onTapGesture { isClicked = true }.allowsWindowActivationEvents(), size: Self.size)
        #expect(await waitUntil { first.hasAppeared })
        first.click(content: Self.point)
        #expect(await waitUntil { isClicked })
        first.close()

        let second = HostedWindow(
            Color.blue.onLongPressGesture(minimumDuration: 3) { isHeld = true }.allowsWindowActivationEvents(), size: Self.size
        )
        #expect(await waitUntil { second.hasAppeared })
        #expect(await hold(in: second.window) { isHeld })
        second.close()
    }

    @Test("A click on a row of a list, which takes the release of the mouse itself, does not end one either")
    func longPressAfterList() async throws {
        var isHeld = false
        let list = HostedWindow(List(0..<2, id: \.self) { Text("Row \($0)") }, size: Self.size)
        #expect(await waitUntil { list.hasAppeared })
        var views = [list.hosting as NSView]
        while let view = views.last, !(view is NSTableView) { views = views.dropLast() + view.subviews }
        let table = try #require(views.last as? NSTableView)
        mouseEvent(.leftMouseUp, in: list.window).map { NSApplication.shared.postEvent($0, atStart: false) }
        mouseEvent(.leftMouseDown, in: list.window).map(table.mouseDown)
        list.close()

        let window = HostedWindow(
            Color.blue.onLongPressGesture(minimumDuration: 3) { isHeld = true }.allowsWindowActivationEvents(), size: Self.size
        )
        #expect(await waitUntil { window.hasAppeared })
        #expect(await hold(in: window.window) { isHeld })
        window.close()
    }

    enum GestureInputKindsName {
        case pointer, pencil

        @available(macOS 27, *)
        var kinds: GestureInputKinds { self == .pointer ? .pointer : .pencil }
    }

    /// Holds the mouse button down in the middle of the window until `isDone`, and says whether it came to that.
    private func hold(in window: NSWindow, until isDone: @MainActor () -> Bool) async -> Bool {
        await waitUntilPressCanLast()
        mouseEvent(.leftMouseDown, in: window).map(window.sendEvent)
        let isThere = await waitUntil { isDone() }
        mouseEvent(.leftMouseUp, in: window).map(window.sendEvent)
        return isThere
    }

    private func mouseEvent(_ type: NSEvent.EventType, in window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: NSPoint(x: 100, y: 100), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        )
    }

    // MARK: - Shortcuts

    @Test("A shortcut with a localization answers the same keys as in SwiftUI, also in a right-to-left page", arguments: [
        ("automatic", KeyboardShortcut.Localization.automatic),
        ("withoutMirroring", KeyboardShortcut.Localization.withoutMirroring),
        ("custom", KeyboardShortcut.Localization.custom),
    ])
    func shortcutLocalization(name: String, localization: KeyboardShortcut.Localization) async throws {
        var presses = 0
        let stock = HostedWindow(
            SwiftUI.Button("Go") { presses += 1 }
                .keyboardShortcut("[", modifiers: [], localization: localization)
                .environment(\.layoutDirection, .rightToLeft),
            size: Self.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        var answered: [Character] = []
        for key: Character in ["[", "]"] {
            let before = presses
            stock.pressShortcut(KeyEquivalent(key))
            _ = await waitUntilStill { presses }
            if presses > before { answered.append(key) }
        }
        stock.close()
        #expect(answered.count == 1)

        let style = #"keyboardShortcut("[", modifiers: [], localization: .\#(name))"#
        let page = try await Page("Button", style: style, text: "Go", direction: .rightToLeft)
        var pageAnswered: [Character] = []
        for key: Character in ["[", "]"] {
            let before = page.activations
            page.window.pressShortcut(KeyEquivalent(key))
            _ = await waitUntilStill { page.activations }
            if page.activations > before { pageAnswered.append(key) }
        }
        #expect(pageAnswered == answered)
        await page.close()
    }

    // MARK: -

    private final class Log {
        var lines: [String] = []
    }

    /// A page with one element, in a window like the one of the SwiftUI view.
    @MainActor
    private final class Page {
        let window: HostedWindow<AnyView>
        private let host = ProgrammaticMockHost()
        private let engine: FyreEngine
        private let session: FyreTabSession
        private var marks = 0

        init(
            _ tag: String,
            style: String,
            name: String? = nil,
            text: String? = nil,
            direction: LayoutDirection = .leftToRight
        ) async throws {
            var attributes = ["style": style]
            attributes["name"] = name
            let content = text.map { [FyreSubtreeNode(id: 3, kind: .text, textValue: $0)] } ?? []
            engine = FyreEngine(host: host)
            session = try await engine.openTab()
            host.emitMeasurement(tabID: session.id, mode: .untilStopped)
            host.emitOps(tabID: session.id, ops: [
                .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                    FyreSubtreeNode(id: 2, kind: .element, tagName: tag, attributes: attributes, children: content),
                ])),
            ])
            window = HostedWindow(
                AnyView(FyreView(session: session).environment(\.layoutDirection, direction).allowsWindowActivationEvents()),
                size: InputFormTests.size
            )
            let window = window, session = session
            #expect(await waitUntil { window.hasAppeared })
            #expect(await waitUntilStill { session.geometry.layoutBox(for: 2) } != nil)
        }

        /// The names of the events that have arrived by now.
        var recorded: [String] {
            host.recordedInputs.compactMap { input in
                if case .customEvent(2, let name, _, _) = input.event { name } else { nil }
            }
        }

        var activations: Int {
            host.recordedInputs.count(where: { $0.event == .activate(nodeID: 2) })
        }

        /// What the element has sent, once everything that the user has done so far has arrived.
        func events() async throws -> [(name: String, detail: [String: Any])] {
            marks += 1
            let mark = "mark\(marks)"
            session.dispatchCustomEvent(1, name: mark)
            #expect(await waitUntil {
                host.recordedInputs.contains {
                    if case .customEvent(1, mark, _, _) = $0.event { true } else { false }
                }
            })
            return try host.recordedInputs.compactMap { input in
                guard case .customEvent(2, let name, let detail, _) = input.event else { return nil }
                let object = try detail.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
                return (name, object as? [String: Any] ?? [:])
            }
        }

        func close() async {
            window.close()
            await engine.shutdown()
        }
    }
}
#endif
