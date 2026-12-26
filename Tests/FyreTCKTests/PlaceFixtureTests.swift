#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Places on a Page

    @Test("A link, a script and the way back lead to the place on the page that the kit expects")
    @MainActor
    func withinAPage() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("navigation/within_a_page.json")).objects("scenarios")
        #expect(scenarios.count == 30)
        for scenario in scenarios {
            let tab = try await PlaceTab(scenario)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab in a window. The engine is the one of the tests, and the scenario says what the user and the scripts do.
@MainActor
private final class PlaceTab {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    /// Where the user is in the history.
    private var index = 0
    private var url: URL

    init(_ scenario: Fixture) async throws {
        url = try scenario.url("url")
        let page = try scenario.string("vml")
        host.registerRoute("/article", vml: page)
        // A page that comes in place and shows the same as the last one stays where it is (client-spec 9.1).
        host.registerRoute("/other", vml: page.replacing("A heading", with: "Another one"))
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: url)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 600))
        #expect(await waitUntil { self.position != nil })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        let (hadKeyboard, lastURL) = (hasKeyboard, url)
        if step.has("user") {
            try await user(step, place: place)
        } else if step.has("script") {
            host.runScript(try step.string("script"), [try step.optional("url") ?? step.string("value")], in: session.id)
        } else if step.has("app") {
            #expect(try step.string("app") == "goes_through_the_history")
            session.goHistory(delta: try step.int("by"))
        } else {
            #expect(try step.string("client") == "says_that_memory_is_critical")
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
        }

        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            guard try message.int("event_kind") == 2 else { continue }
            (index, url) = (try message.int("entry_index"), try message.url("url"))
        }
        #expect(await waitUntil { self.session.pageURL == self.url && self.session.navigation.currentEntryIndex == self.index }, place)
        // Without a number, the field with the focus only has to be in sight.
        let goal = try step.optional("scrolled_to", as: Double.self)
        func isThere() -> Bool { goal == nil ? isFieldInSight : position == goal }
        #expect(await waitUntil(condition: isThere), "\(place): \(position ?? -1)")
        await settle()
        #expect(isThere(), place)
        let pages = [session.navigation.rootEntry].compactMap(\.self) + session.navigation.path
        #expect(try pages.map(\.url.absoluteString) == step.strings("stack"), place)
        // On a Mac, SwiftUI itself gives the keyboard to the first field of a page if the page before had it.
        if step.has("focus") || !hadKeyboard || url.path() == lastURL.path() { #expect(hasKeyboard == step.has("focus"), place) }
        #expect(try targets == [step.optional("target", as: String.self)].compactMap(\.self), place)
    }

    private func user(_ step: Fixture, place: Comment) async throws {
        switch try step.string("user") {
        case "scrolls":
            let distance = try step.double("to") - (position ?? 0)
            await window.scroll(try #require(scrollView, place), by: Int32(distance))
        case "follows_a_link":
            session.navigate(to: try step.url("url"), presentationHint: try step.choice("presentation_hint", of: [nil, .push]))
        case "goes_back": goBack(to: index - (try step.int("by")))
        case "reloads": session.reload()
        case let action: throw Fixture.Problem.field("user", in: action)
        }
    }

    /// With the button of the stack, which can lead over several pages. If the page stays, the app has a button for that.
    private func goBack(to goal: Int) {
        let pages = [session.navigation.rootEntry] + session.navigation.path
        guard let position = pages.firstIndex(where: { $0?.entryIndex == goal }) else {
            return session.goHistory(delta: goal - index)
        }
        let stack = FyreStackID.client(from: 0)
        session.setStackItems(Array(session.stackItems(in: stack).prefix(position)), in: stack)
    }

    /// Waits until the client and the engine have heard everything from each other, and nothing moves any more.
    private func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        _ = await waitUntilStill {
            window.layout()
            return all(NSScrollView.self).map(\.contentView.bounds)
        }
    }

    // MARK: What is on the screen

    /// How far the page has scrolled, also for the engine. The bar of a stack covers what is above that.
    private var position: Double? {
        guard let scrollView, let node = session.store.root?.descendant(withID: "main") else { return nil }
        let position = Double(scrollView.contentView.bounds.minY + scrollView.contentView.contentInsets.top).rounded()
        return session.geometry.scrollPosition(for: node.id)?.offsetY.rounded() == position ? position : nil
    }

    /// While a page slides in, there are two.
    private var scrollView: NSScrollView? {
        let found = all(NSScrollView.self)
        return found.count == 1 ? found[0] : nil
    }

    private var hasKeyboard: Bool { fieldWithKeyboard != nil }
    private var fieldWithKeyboard: NSTextField? { all(NSTextField.self).first { $0.currentEditor() != nil } }

    private var isFieldInSight: Bool {
        guard let scrollView, let field = fieldWithKeyboard else { return false }
        return scrollView.documentVisibleRect.contains(field.convert(field.bounds, to: scrollView.documentView))
    }

    /// What `:target { bold(); }` finds.
    private var targets: [String] {
        let nodes = session.store.root?.nodesOfPage.values.filter { node in
            node.resolvedStyleStatements?.contains { $0.hasPrefix("bold") } == true
        }
        return nodes?.compactMap(\.explicitID) ?? []
    }

    private func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews
        }
        return found
    }
}
#endif
