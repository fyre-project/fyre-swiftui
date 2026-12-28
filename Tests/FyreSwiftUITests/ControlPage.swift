#if os(macOS)
import AppKit
#endif
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

#if os(macOS)
/// A page with one control, its engine, and the window that shows it to a user.
@MainActor
final class ControlPage {
    /// What the system knows about the user.
    @MainActor
    @Observable
    final class User {
        var timeZone = TimeZone.gmt
        var calendar = Calendar(identifier: .gregorian)
        var locale = Locale(identifier: "en_US")
    }

    private final class Record: Sendable {
        let inputs = Mutex<[FyreInputEvent]>([])
    }

    private struct Screen: View {
        let session: FyreTabSession
        let user: User

        var body: some View {
            FyreView(session: session)
                .environment(\.timeZone, user.timeZone)
                .environment(\.calendar, user.calendar)
                .environment(\.locale, user.locale)
                // No test opens the browser of whoever runs it.
                .environment(\.openURL, OpenURLAction { _ in .discarded })
        }
    }

    let user = User()
    let window: HostedWindow<AnyView>
    let node: FyreNode
    let session: FyreTabSession
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let record = Record()

    /// The control is the first `element` of the page, or else the first one with a value.
    init(
        _ vml: String, element: String? = nil, now: Date? = nil, user change: (User) throws -> Void = { _ in }
    ) async throws {
        try change(user)
        if let now { host.setTime(now) }
        host.registerRoute("/", vml: vml)
        host.onInput { [record] _, _, event in record.inputs.withLock { $0.append(event) } }
        engine = FyreEngine(host: host)
        engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "26.0", timeZone: user.timeZone.identifier))
        session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let session = session
        #expect(await waitUntil { session.hasRenderedBody })
        let elements = session.store.root?.all { element == nil ? $0.controlState != .none : $0.tagName == element }
        node = try #require(elements?.first)
        window = HostedWindow(AnyView(Screen(session: session, user: user)), size: CGSize(width: 400, height: 300))
        let window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    /// The value as the page and a script find it, once the engine has answered the last edit.
    func value() async -> FyreControlState? {
        #expect(await waitUntil { self.node.acknowledgedEditRevision == self.node.outboundEditRevision })
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let next = nodes.popLast() {
            if next.id == node.id { return next.controlState }
            nodes += next.children
        }
        return nil
    }

    /// What the user has done, as the engine has heard it.
    var heard: [FyreInputEvent] { record.inputs.withLock { $0 } }

    /// Changes an attribute of the control, as a script does.
    func set(_ name: String, _ value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: name, value: value)])
    }

    /// The first view of this type, as it is now.
    func view<Found: NSView>(_ type: Found.Type) -> Found? {
        window.layout()
        return window.view(type)
    }

    /// Puts the cursor into the text control.
    func edit() async throws -> NSTextView {
        let control = try #require(view(NSTextField.self) ?? view(NSTextView.self) as NSView?)
        #expect(window.window.makeFirstResponder(control))
        #expect(await waitUntil { self.session.focusedTextControlID == self.node.id })
        return try #require((control as? NSTextField)?.currentEditor() as? NSTextView ?? control as? NSTextView)
    }

    /// Does what a control does when the user has changed it.
    func use<Control: NSControl>(_ type: Control.Type, change: (Control) -> Void) throws {
        let control = try #require(view(type))
        change(control)
        control.sendAction(control.action, to: control.target)
    }
}

/// Every position that the cursor of a text has had, also for a moment.
@MainActor
final class CursorTrail {
    /// The positions in the order in which the cursor got them. The same one twice in a row counts once.
    private(set) var positions: [NSRange] = []
    /// The same with the text, and whether an update of SwiftUI has moved the cursor. For the message of a failed test.
    private(set) var story: [String] = []
    private var observer: NSObjectProtocol?

    init(_ editor: NSTextView) {
        observer = NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: editor, queue: nil
        ) { [weak self, weak editor] _ in
            MainActor.assumeIsolated {
                guard let self, let editor else { return }
                let position = editor.selectedRange()
                let isUpdate = Thread.callStackSymbols.contains { $0.contains("updateNSView") }
                self.story.append("{\(position.location), \(position.length)} \(editor.string)\(isUpdate ? ", by SwiftUI" : "")")
                if self.positions.last != position { self.positions.append(position) }
            }
        }
    }

    func stop() { observer.map(NotificationCenter.default.removeObserver) }
}

extension HostedWindow {
    func view<Found: NSView>(_ type: Found.Type) -> Found? {
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if let found = view as? Found { return found }
            views += view.subviews.reversed()
        }
        return nil
    }
}
#endif

extension FyreNode {
    /// The elements of the page that match, from top to bottom.
    func all(where matches: (FyreNode) -> Bool) -> [FyreNode] {
        var found: [FyreNode] = []
        var stack = [self]
        while let node = stack.popLast() {
            if matches(node) { found.append(node) }
            stack += node.children.reversed()
        }
        return found
    }
}
