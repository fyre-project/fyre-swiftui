import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Pull to Refresh

    @Test("After a pull, the spinner stays for as long as the kit expects")
    @MainActor
    func refreshes() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("events/refresh.json"))
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 15)
        for scenario in scenarios {
            let tab = try await RefreshTab(fixture)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab without a window. The scenario says what the user, the scripts and the clock do.
@MainActor
private final class RefreshTab {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let scripts = Scripts()
    private let time = ManualTime()
    /// The elements with a spinner.
    private var spinning: Set<String> = []

    /// The scripts of the page. They can run in the middle of an event, on a thread of the engine.
    private final class Scripts: Sendable {
        struct Call: Sendable {
            let method: String
            var nodeID: FyreNodeID = 0
            var promise = ""
            var attribute = (name: "", value: "")
            var throwsError = false
        }

        /// What happens during the next event with this name.
        let next = Mutex<(event: String, calls: [Call])>(("", []))
        /// The numbers of the promises, by their names in the kit.
        private let promises = Mutex<[String: String]>([:])

        func run(during event: String, of tabID: FyreTabID, on host: LocalVMLMockHost?) {
            let calls = next.withLock { next in
                defer { if next.event == event { next = ("", []) } }
                return next.event == event ? next.calls : []
            }
            if let host { for call in calls { run(call, in: tabID, on: host) } }
        }

        func run(_ call: Call, in tabID: FyreTabID, on host: LocalVMLMockHost) {
            switch call.method {
            case "event.waitUntil":
                // An exception of the web is nothing that a function of the app can throw. So there is no answer then.
                guard case .value(let number)? = host.runScript(call.method, on: call.nodeID, in: tabID) else {
                    #expect(call.throwsError)
                    return
                }
                #expect(!call.throwsError)
                promises.withLock { $0[call.promise] = number }
            case "promise.settled":
                host.runScript(call.method, [promises.withLock { $0[call.promise] } ?? ""], in: tabID)
            case "setAttribute":
                host.emitOps(tabID: tabID, ops: [
                    .setAttribute(nodeID: call.nodeID, name: call.attribute.name, value: call.attribute.value),
                ])
            case "confirm":
                host.emitDialog(FyreDialogRequest(
                    id: 1, tabID: tabID, origin: "https://app.example", kind: .confirm(message: "Really?")
                ))
            default: Issue.record("There is no script \(call.method)")
            }
        }
    }

    init(_ fixture: Fixture) async throws {
        let url = try fixture.url("url")
        host.registerRoute(url.path(), vml: try fixture.string("vml"))
        host.registerRoute("/next", vml: "<Text>Next</Text>")
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: url)
        #expect(await waitUntil { self.session.pageURL == url && self.session.store.root != nil })
        session.navigation.onForget = nil
        session.sleep = time.wait(for:)
        host.onPageEvent { [scripts, weak host] tabID, name in
            scripts.run(during: name, of: tabID, on: host)
            return false
        }
        host.onDialogResponse { [scripts, tabID = session.id] host, _, _ in
            scripts.run(during: "answer", of: tabID, on: host)
        }
    }

    func close() async { await engine.shutdown() }

    func run(_ step: Fixture, place: Comment) async throws {
        let calls = try step.has("calls") ? step.objects("calls").map(call) : []
        func prepare(_ event: String) { scripts.next.withLock { $0 = (event, calls) } }
        if step.has("script") {
            scripts.run(try call(step), in: session.id, on: host)
        } else if step.has("time_passes_ms") {
            await time.pass(.milliseconds(try step.int("time_passes_ms")))
        } else if step.has("app") {
            session.navigate(to: try step.url("url"), presentationHint: nil)
        } else if step.has("client") {
            await engine.closeTab(session)
        } else {
            switch try step.string("user") {
            case "pulls":
                prepare("refresh")
                try pull(step.string("id"))
            case "taps":
                prepare("click")
                session.activate(try node(step.string("id")).id)
            case "answers":
                prepare("answer")
                #expect(await waitUntil { self.session.activeDialog != nil }, place)
                session.respondToDialog(try step.bool("accepted") ? .accepted(text: nil) : .dismissed)
            case "goes_back": session.goBack()
            case let action: throw Fixture.Problem.field("user", in: action)
            }
        }
        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            guard try message.int("event_kind") == 2 else { continue }
            let url = try message.url("url")
            #expect(await waitUntil { self.session.pageURL == url }, place)
        }
        if !session.isInvalidated { await settle() }
        let hasRun = scripts.next.withLock { $0.calls.isEmpty }
        #expect(hasRun, place)
        let expected = Set(try step.strings("spins"))
        #expect(await waitUntil { self.spinning == expected }, "\(place): \(spinning)")
    }

    /// The user pulls an element down. The spinner is there until SwiftUI's function ends.
    private func pull(_ id: String) throws {
        let spinner = try #require(session.refresh(try node(id), event: "refresh", isFrozen: false))
        spinning.insert(id)
        Task {
            for await _ in spinner {}
            spinning.remove(id)
        }
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    private func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        // A spinner that ends needs a few turns.
        for _ in 1...20 { await Task.yield() }
    }

    private func call(_ script: Fixture) throws -> Scripts.Call {
        var call = Scripts.Call(method: try script.string("script"))
        // The page with the element can be gone, but a promise can still end.
        if let id = try script.optional("id", as: String.self) { call.nodeID = try node(id).id }
        call.promise = try script.optional("promise") ?? ""
        if script.has("name") { call.attribute = (try script.string("name"), try script.string("value")) }
        call.throwsError = script.has("throws")
        return call
    }

    private func node(_ id: String) throws -> FyreNode {
        try #require(session.store.root?.descendant(withID: id))
    }
}
