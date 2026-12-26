import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - While a Page Loads

    @Test("The app hears when a page begins to load and when that ends, and after a push the next screen is there meanwhile")
    @MainActor
    func loading() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("navigation/loading.json"))
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 185)
        for scenario in scenarios {
            let tab = try await LoadingTab(fixture)
            let id = try scenario.string("id")
            let first = try scenario.bool("starts_empty") ? [] : fixture.objects("first_steps")
            for (index, step) in first.enumerated() { try await tab.run(step, place: "\(id), first step \(index + 1)") }
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(id), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab without a window. The engine is the one of the tests, and the scenario says when the server answers.
@MainActor
private final class LoadingTab {
    /// The requests that wait for an answer, and what a script does during the `click` of the user.
    private final class Server: Sendable {
        let requests = Mutex<[FyreRouteRequest]>([])
        let onClick = Mutex<(@Sendable () -> Void)?>(nil)
    }

    private let vml: String
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let server = Server()
    /// What the messages of the scenario say.
    private var isLoading = false
    private var hasNextScreen = false
    private var url: URL?
    private var index = 0

    init(_ fixture: Fixture) async throws {
        vml = try fixture.string("vml")
        host.registerDynamicRoute("*") { [server] request in
            server.requests.withLock { $0.append(request) }
            return .later
        }
        host.onPageEvent { [server] _, name in
            if name == "click" { server.onClick.withLock(\.self)?() }
            return false
        }
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        engine.additionalSites = ["https://app.example"]
        session = try await engine.openTab()
        // This app has windows, but nobody looks into the new one.
        session.navigation.onWindowOpen = { _ in }
    }

    func close() async { await engine.shutdown() }

    func run(_ step: Fixture, place: Comment) async throws {
        if step.has("user") {
            try user(step, place: place)
        } else if step.has("script") {
            try script(step)()
        } else if step.has("server") {
            let url = try step.url("url")
            let request = server.requests.withLock { requests in
                requests.lastIndex { $0.url == url }.map { requests.remove(at: $0) }
            }
            host.sendAnswer(try answer(step), to: try #require(request, place).id)
        } else if step.has("app") {
            if try step.string("app") == "retries" {
                session.retry(isFromUser: false)
            } else {
                session.navigate(to: try step.url("url"), presentationHint: try step.presentationHint())
            }
        } else if try step.string("client") == "stops" {
            session.stopLoading()
        } else {
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
        }
        await settle()

        for event in try step.objects("expected") where event.has("client_gets") { try follow(event.object("client_gets")) }
        #expect(session.isLoading == isLoading, place)
        #expect((session.navigation.nextScreen != nil) == hasNextScreen, place)
        #expect(session.pageURL == url && session.navigation.currentEntryIndex == index, place)
    }

    private func follow(_ message: Fixture) throws {
        switch try message.int("event_kind") {
        case 19: (isLoading, hasNextScreen) = (true, try hasNextScreen || [.push, .sheet].contains(message.presentationHint()))
        // After a failure, the screen says so.
        case 20: (isLoading, hasNextScreen) = (false, try hasNextScreen && message.abortReason() == .failure)
        case 2:
            (url, index) = (try message.url("url"), try message.int("entry_index"))
            if try message.int("kind") == 0 { (isLoading, hasNextScreen) = (false, false) }
        default: break
        }
    }

    private func answer(_ step: Fixture) throws -> FyreRouteResponse {
        guard step.has("answer") else { return .vml(vml) }
        let answer = try step.object("answer")
        var headers = try answer.get("headers", as: [String: String].self)
        return FyreRouteResponse(
            status: try answer.int("status"), contentType: headers.removeValue(forKey: "Content-Type"),
            location: headers.removeValue(forKey: "Location"), headers: headers, body: Data(try answer.string("body").utf8)
        )
    }

    private func user(_ step: Fixture, place: Comment) throws {
        switch try step.string("user") {
        case "taps":
            let scripts = try step.optional("calls", as: [[String: Any]].self)?.map { try script(Fixture($0)) } ?? []
            server.onClick.withLock { $0 = { scripts.forEach { $0() } } }
            session.activate(try element(step.string("id")).id)
        case "types": session.editControl(try element("search what").id, state: .text(value: "coffee"))
        case "goes_back": session.goHistory(delta: -(try step.int("by")))
        case "reloads": session.reload()
        case "retries": session.retry()
        case "answers": session.respondToDialog(try step.bool("accepted") ? .accepted(text: nil) : .dismissed)
        case let action: throw Fixture.Problem.field("user", in: action)
        }
    }

    private func element(_ id: String) throws -> FyreNode { try #require(session.store.root?.descendant(withID: id)) }

    private func script(_ step: Fixture) throws -> @Sendable () -> Void {
        let method = try step.string("script"), tabID = session.id
        let nodeID = try step.optional("id", as: String.self).map { try element($0).id } ?? 0
        let argument = try step.optional("url", as: String.self) ?? step.optional("value") ?? step.optional("by", as: Int.self).map(String.init)
        let arguments = method == "addEventListener" ? ["beforeunload", "preventDefault"] : [argument].compactMap(\.self)
        return { [host] in host.runScript(method, arguments, on: nodeID, in: tabID) }
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    private func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        // Something newer can still take over the next screen for a moment.
        #expect(await waitUntil { self.session.navigation.nextScreen?.isOver != true })
    }
}
