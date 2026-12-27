import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Pushes and Sheets of a Script

    @Test("A script opens its next page as a push, on a sheet, as a cover or as the new start, also if it says so only later")
    @MainActor
    func viewTransitions() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("navigation/view_transitions.json"))
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 35)
        for scenario in scenarios {
            let tab = try await TransitionTab(fixture)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab without a window. The engine is the one of the tests, and the scenario says what the user and the scripts do.
@MainActor
private final class TransitionTab {
    /// What a script does during the `click` of the user, and whether it stops the event.
    private final class ClickHandler: Sendable {
        let onClick = Mutex<(@Sendable () -> Bool)?>(nil)
    }

    /// The numbers of the transitions by their names in the scenario.
    private final class Transitions: Sendable {
        let numbers = Mutex<[String: String]>([:])
    }

    /// An entry of the history, and the native page that shows it.
    private struct Entry {
        var url: String
        let page: Int
        /// How this native page has been opened.
        let hint: FyrePresentationHint?
    }

    /// The addresses on the screen.
    private struct Screen: Equatable {
        var stack: [String] = []
        var modals: [Modal] = []

        struct Modal: Equatable {
            var url: String
            let hint: FyrePresentationHint?
        }
    }

    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let clickHandler = ClickHandler()
    private let transitions = Transitions()
    private var entries: [Entry]
    private var index = 0
    private var pageCount = 1

    init(_ fixture: Fixture) async throws {
        let url = try fixture.url("url"), page = FyreRouteResponse.vml(try fixture.string("vml"))
        host.registerDynamicRoute("*") { _ in page }
        host.onPageEvent { [clickHandler] _, name in name == "click" && clickHandler.onClick.withLock(\.self)?() == true }
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        session = try await engine.openTab(url: url)
        entries = [Entry(url: url.absoluteString, page: 0, hint: nil)]
        await settle()
    }

    func close() async { await engine.shutdown() }

    func run(_ step: Fixture, place: Comment) async throws {
        if step.has("user") {
            let node = try #require(session.store.root?.descendant(withID: try step.string("id")), place)
            if try step.string("user") == "types" {
                session.editControl(node.id, state: .text(value: try step.string("text")))
            } else {
                let stops = try step.bool("stopped"), calls = try step.optional("calls", as: [[String: Any]].self)?.map(Fixture.init) ?? []
                let scripts = try calls.map { try script($0, place: place) }
                clickHandler.onClick.withLock { $0 = { scripts.forEach { $0() }; return stops } }
                session.activate(node.id)
            }
        } else if step.has("script") {
            try script(step, place: place)()
        } else if step.has("app") {
            #expect(try step.string("app") == "goes_through_the_history", place)
            session.goHistory(delta: try step.int("by"))
        } else {
            host.advanceClock(by: .milliseconds(try step.int("time_passes_ms")))
        }
        await settle()

        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            if try message.int("event_kind") == 2 { try follow(message) }
        }
        #expect(shown == expected, place)
        #expect(session.pageURL?.absoluteString == entries[index].url, place)
        #expect(session.navigation.currentEntryIndex == index, place)
        #expect(host.queryTabHistory(tabID: session.id)?.urls == entries.map(\.url), place)
    }

    /// What a script does.
    private func script(_ step: Fixture, place: Comment) throws -> @Sendable () -> Void {
        let method = try step.string("script"), tabID = session.id
        let nodeID = try step.optional("id", as: String.self).map { try #require(session.store.root?.descendant(withID: $0), place).id } ?? 0
        if method == "setAttribute" {
            let change = RenderOp.setAttribute(nodeID: nodeID, name: try step.string("name"), value: try step.string("value"))
            return { [host] in _ = host.emitOps(tabID: tabID, ops: [change]) }
        }
        let name = try step.optional("transition") ?? "", types = try step.optional("types", as: [String].self) ?? []
        let url = try step.optional("url", as: String.self)
        return { [host, transitions] in
            if method == "document.startViewTransition" {
                guard case .value(let number) = host.runScript(method, types, in: tabID) else { return }
                transitions.numbers.withLock { $0[name] = number }
            } else {
                let number = transitions.numbers.withLock { $0[name] }
                host.runScript(method, [number, url].compactMap(\.self) + types, on: nodeID, in: tabID)
            }
        }
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    private func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
    }

    // MARK: What the user sees

    /// Does what the message says.
    private func follow(_ message: Fixture) throws {
        let url = try message.string("url"), hint = try message.presentationHint()
        let isBack = try message.int("kind") == 3 || message.bool("is_restored")
        index = try message.int("entry_index")
        if isBack { return }
        if try message.int("kind") == 2, hint == nil {
            entries[index].url = url
        } else if hint == .popToRoot {
            entries = [Entry(url: url, page: newPage(), hint: nil)]
        } else if hint == nil {
            entries = entries.prefix(index) + [Entry(url: url, page: entries[index - 1].page, hint: entries[index - 1].hint)]
        } else {
            entries = entries.prefix(index) + [Entry(url: url, page: newPage(), hint: hint)]
        }
    }

    private func newPage() -> Int {
        pageCount += 1
        return pageCount
    }

    private var expected: Screen {
        var screen = Screen()
        for (position, entry) in entries[...index].enumerated() {
            let isNew = position == 0 || entries[position - 1].page != entry.page
            switch entry.hint {
            case .sheet, .fullScreenCover:
                let modal = Screen.Modal(url: entry.url, hint: entry.hint)
                if isNew { screen.modals.append(modal) } else { screen.modals[screen.modals.count - 1] = modal }
            default:
                if isNew { screen = Screen(stack: screen.stack + [entry.url]) } else { screen.stack[screen.stack.count - 1] = entry.url }
            }
        }
        return screen
    }

    private var shown: Screen {
        let navigation = session.navigation
        func url(_ entry: NavigationCoordinator.StackEntry) -> String { navigation.current(entry).url.absoluteString }
        return Screen(
            stack: session.pages.compactMap(\.self).map(url),
            modals: navigation.modals.map { Screen.Modal(url: url($0), hint: $0.presentationHint) }
        )
    }
}
