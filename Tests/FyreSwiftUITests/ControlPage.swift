#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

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

    private struct Screen: View {
        let session: FyreTabSession
        let user: User

        var body: some View {
            FyreView(session: session)
                .environment(\.timeZone, user.timeZone)
                .environment(\.calendar, user.calendar)
                .environment(\.locale, user.locale)
        }
    }

    let user = User()
    let window: HostedWindow<AnyView>
    let node: FyreNode
    let session: FyreTabSession
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine

    /// The control is the first element of the page with a value, or else the first one.
    init(_ vml: String, now: Date? = nil, user change: (User) throws -> Void = { _ in }) async throws {
        try change(user)
        if let now { host.setTime(now) }
        host.registerRoute("/", vml: vml)
        engine = FyreEngine(host: host)
        engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "26.0", timeZone: user.timeZone.identifier))
        session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let session = session
        #expect(await waitUntil { session.hasRenderedBody })
        node = try #require(session.store.root?.all { $0.controlState != .none }.first)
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

    /// Changes an attribute of the control, as a script does.
    func set(_ name: String, _ value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: name, value: value)])
    }

    /// The first view of this type, as it is now.
    func view<Found: NSView>(_ type: Found.Type) -> Found? {
        window.layout()
        return window.view(type)
    }

    /// Does what a control does when the user has changed it.
    func use<Control: NSControl>(_ type: Control.Type, change: (Control) -> Void) throws {
        let control = try #require(view(type))
        change(control)
        control.sendAction(control.action, to: control.target)
    }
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

import FyreSwiftUI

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
