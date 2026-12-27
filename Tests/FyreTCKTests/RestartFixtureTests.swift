import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - After a Restart

    @Test("After a restart, a tab has all its pages again, with what the user has typed and with what the scripts keep")
    @MainActor
    func restart() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("navigation/restart.json"))
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 12)
        for scenario in scenarios {
            let app = try await App(fixture)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await app.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await app.close()
        }
    }
}

/// An app with one tab and without a window. When it starts again, only the server is the same, and what the tab has saved.
@MainActor
private final class App {
    private final class Server: Sendable {
        let requests = Mutex<[String]>([])
        let answers = Mutex<[FyreRouteResponse]>([])
    }

    private static let home = URL(string: "https://app.example/")!
    private static let fields = ["name", "password", "code", "card", "note"]

    private let page: FyreRouteResponse
    private let server = Server()
    private var sites: [String]
    private var host = LocalVMLMockHost()
    private var engine: FyreEngine
    private var session: FyreTabSession

    init(_ fixture: Fixture) async throws {
        page = .vml(try fixture.string("vml"))
        sites = try fixture.strings("sites")
        engine = FyreEngine(host: host)
        session = try await Self.launch(engine, host, server, page, sites: sites)
        await settle()
    }

    func close() async { await engine.shutdown() }

    private static func launch(
        _ engine: FyreEngine, _ host: LocalVMLMockHost, _ server: Server, _ page: FyreRouteResponse, sites: [String]
    ) async throws -> FyreTabSession {
        host.registerDynamicRoute("*") { request in
            server.requests.withLock { $0.append(request.url.absoluteString) }
            return server.answers.withLock { $0.isEmpty ? page : $0.removeFirst() }
        }
        engine.additionalSites = Set(sites)
        return try await engine.openTab(url: home)
    }

    func run(_ step: Fixture, place: Comment) async throws {
        server.requests.withLock { $0 = [] }
        if step.has("system") {
            try await restart(step, place: place)
        } else if step.has("user") {
            try user(step, place: place)
        } else if step.has("script") {
            host.runScript(try step.string("script"), try ["key", "url", "value"].compactMap { try step.optional($0) }, in: session.id)
        } else {
            #expect(try step.string("app") == "goes_through_the_history", place)
            session.goHistory(delta: try step.int("by"))
        }
        await settle()
        try check(step, place: place)
    }

    /// The system ends the app and starts it again. The tab opens its first page before the app finds what it has saved.
    private func restart(_ step: Fixture, place: Comment) async throws {
        let stacks = try #require(session.navigation.saved, place)
        func size(_ tab: FyreSavedTab) -> Int? { try? JSONEncoder().encode(tab).count }
        // As a text, three bytes of the engine need four.
        let room = try #require(size(FyreSavedTab(history: Data(), stacks: stacks)), place) + (try step.int("max_bytes") + 4) / 3 * 4
        var tab = try #require(session.savedTab(maxBytes: room, size: size), place)
        #expect(try tab.history.count <= step.int("max_bytes"), place)
        if try step.optional("is_damaged") == true { tab.history = tab.history.prefix(tab.history.count / 2) }
        let entry = try #require(session.navigation.topEntry, place)
        let saved = FyreRestorableSessionState(currentURL: entry.url, title: entry.title, tab: tab).encodedData()
        await engine.shutdown()

        sites = try step.optional("sites") ?? sites
        host = LocalVMLMockHost()
        engine = FyreEngine(host: host)
        session = try await Self.launch(engine, host, server, page, sites: sites)
        await settle()
        server.requests.withLock { $0 = [] }
        let answers = try step.optional("answers", as: [[String: Any]].self)?.map { FyreRouteResponse(status: try Fixture($0).int("status")) }
        server.answers.withLock { $0 = answers ?? [] }
        FyreSessionStateRestorer().restoreIfNeeded(into: session, from: saved, defaultURL: Self.home)
        await settle()
    }

    private func user(_ step: Fixture, place: Comment) throws {
        switch try step.string("user") {
        case "opens": session.navigate(to: try step.url("url"), presentationHint: try step.choice("presentation_hint", of: [nil, .push, .replace, .sheet]))
        case "types": session.editControl(try #require(node(step.string("id")), place).id, state: .text(value: try step.string("text")))
        case "switches_on": session.editControl(try #require(node(step.string("id")), place).id, state: .checked(true))
        case "taps": session.activate(try #require(node(step.string("id")), place).id)
        case "scrolls": report(try step.double("to"), of: try #require(node("main"), place), isFromUser: true)
        case "goes_back": session.goHistory(delta: -(try step.int("by")))
        case "retries": session.retry()
        case let action: throw Fixture.Problem.field("user", in: action)
        }
    }

    private func check(_ step: Fixture, place: Comment) throws {
        let expected = try step.objects("expected")
        let requests = try expected.filter { $0.has("server_gets") }.map { try $0.object("server_gets").string("url") }
        #expect(server.requests.withLock(\.self) == requests, place)
        let history = try step.object("history"), seen = host.queryTabHistory(tabID: session.id)
        #expect(try seen?.urls == history.strings("urls"), place)
        #expect(try seen.map { Int($0.currentIndex) } == history.int("index"), place)
        #expect(session.navigation.currentEntryIndex == seen.map { Int($0.currentIndex) }, place)

        func url(_ entry: NavigationCoordinator.StackEntry) -> String { session.navigation.current(entry).url.absoluteString }
        #expect(try session.pages.compactMap(\.self).map(url) == step.strings("stack"), place)
        #expect(try session.navigation.modals.map(url) == step.strings("sheets"), place)

        let typed = try step.object("typed")
        for name in Self.fields { #expect(try node(name)?.typedText ?? "" == typed.optional(name) ?? "", "\(place): \(name)") }
        #expect(node("news").map { $0.controlState == .checked(true) } ?? false == typed.has("news"), place)
        #expect(script("history.state") == (try step.optional("state") ?? "null"), place)
        let kept = try step.object("session_storage")
        for key in ["cart", "draft"] {
            let value = try kept.optional(key, as: String.self).map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            #expect(script("sessionStorage.getItem", key) == value ?? "null", place)
        }

        // The view goes where the last command of the engine leads.
        let messages = try expected.filter { $0.has("client_gets") }.map { try $0.object("client_gets") }
        guard let command = try messages.last(where: { $0.has("commands") })?.objects("commands").last else { return }
        let goal = FyreScrollCommand.Target.offset(containerNodeID: try #require(node("main"), place).id, x: 0, y: try command.double("y"))
        if session.navigation.modals.isEmpty { #expect(session.latestScrollCommand?.target == goal, place) }
    }

    private func node(_ id: String) -> FyreNode? { session.store.root?.descendant(withID: id) }

    private func report(_ y: Double, of view: FyreNode, isFromUser: Bool) {
        let metrics = FyreScrollMetrics(offsetX: 0, offsetY: y, contentWidth: 320, contentHeight: 10_000, viewportWidth: 320, viewportHeight: 800)
        session.geometry.updateScroll(view.id, metrics: metrics, isFromUser: isFromUser)
    }

    /// Without a window, no view says where it is. A new one is at its start, or where the engine has led it.
    private func reportNewView() {
        guard let view = node("main"), session.geometry.scrollPosition(for: view.id) == nil else { return }
        let goal: Double = if case .offset(view.id, _, let y) = session.latestScrollCommand?.target { y } else { 0 }
        report(goal, of: view, isFromUser: false)
    }

    /// What a script gets, as JSON. Without a page, there is no script, and nothing that it could find.
    private func script(_ method: String, _ arguments: String...) -> String {
        guard case .value(let json) = host.runScript(method, arguments, in: session.id) else { return "null" }
        return json
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it. A sheet only opens again after that,
    /// when the page below is there. No scenario has more than two of them.
    private func settle() async {
        for _ in 1...3 {
            await host.catchUp(with: session)
            session.clearDiagnostics()
            host.emitConsole(tabID: session.id, level: .warning, message: "settled")
            #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        }
        reportNewView()
    }
}
