import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Leaving a Page

    @Test("The client waits while a page can ask, asks the user, and shows the page that the kit expects")
    @MainActor
    func leavingPages() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("navigation/leaving.json")).objects("scenarios")
        #expect(scenarios.count == 122)
        for scenario in scenarios {
            let tab = try await LeavingTab(scenario)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab without a window. The engine is the one of the tests, and the scenario says what the user, the scripts and the
/// server do.
@MainActor
private final class LeavingTab {
    private nonisolated static let page = """
    <WebForm id="form" method="post"><VStack>
        <TextField id="field" name="a" /><Button id="send" type="submit">Send</Button>
        <NavigationLink id="push" destination="/" /><HyperlinkButton id="in place" NavigateUri="/" />
    </VStack></WebForm>
    """
    private static let hints: [FyrePresentationHint?] = [nil, .push, .replace, .sheet, .fullScreenCover, .popToRoot]

    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    /// What the server answers next. After that, it always answers with a page.
    private let answers = Server()
    /// What the user has to see.
    private var index = 0
    private var url: URL
    /// What the engine still has when the client is ahead of it.
    private var pageOfEngine: (index: Int, url: URL)?
    private var isAsked = false
    private var hasFailed = false
    /// The entry of the page that can ask.
    private var asker: Int?
    /// The entries of the pages that the user has seen, by their addresses.
    private var entries: [URL: NavigationCoordinator.StackEntry] = [:]
    /// Says whether the tab has closed, once the user has closed the window.
    private var closing: Task<Bool, Never>?
    private var isClosed = false

    private final class Server: Sendable {
        let next = Mutex<[FyreRouteResponse]>([])
    }

    init(_ scenario: Fixture) async throws {
        let pages = try scenario.objects("pages")
        // A server can lead to an address that no step has.
        let requests = try scenario.objects("steps").flatMap { try $0.objects("expected") }.filter { $0.has("server_gets") }
        let addresses = try pages.map { try $0.string("url") } + requests.map { try $0.object("server_gets").string("url") }
        for address in addresses.compactMap({ URL(string: $0) }) {
            host.registerDynamicRoute(address.path) { [answers] _ in
                answers.next.withLock { $0.isEmpty ? .vml(LeavingTab.page) : $0.removeFirst() }
            }
        }
        host.setTime(Date(timeIntervalSince1970: 0))
        url = try pages[0].url("url")
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        session = try await engine.openTab(url: url, isScriptClosable: scenario.bool("is_script_closable"))
        // The client never loses its patience, because the time of the engine does not pass by itself. Shorter waits end.
        session.sleep = { duration in _ = await waitUntil(timeout: .seconds(3600)) { duration < .seconds(2) || Task.isCancelled } }
        // There is no other stack here, so the client must not say that none shows a page. `StackFixtureTests` has several.
        session.navigation.onForget = nil
        for (index, page) in pages.enumerated() {
            if index > 0 {
                (self.index, url) = (index, try page.url("url"))
                session.navigate(to: url, presentationHint: .push)
            }
            #expect(await waitUntil { self.showsItsPage && self.session.pageURL == self.url })
            entries[url] = session.navigation.topEntry
            if page.has("listener") { try listen(page) }
            if try page.bool("is_touched") { await touch() }
        }
        await settle()
        let id = try scenario.string("id")
        asker = try scenario.entry("entry_that_can_ask")
        #expect(session.navigation.entryThatCanAsk == asker, "\(id)")
    }

    func close() async { await engine.shutdown() }

    private var showsItsPage: Bool {
        session.navigation.topEntry?.entryIndex == index && session.navigation.activeURL == url
    }

    /// A script of the page listens for `beforeunload`.
    private func listen(_ listener: Fixture) throws {
        let actions = ["cancels": ["preventDefault"], "hangs": ["hang"], "does_nothing": []]
        let action = try #require(actions[try listener.string("listener")])
        let time = try listener.int("answers_after_ms")
        host.runScript("addEventListener", ["beforeunload"] + action + (time > 0 ? ["\(time)"] : []), in: session.id)
    }

    /// The user presses a key.
    private func touch() async {
        let key = FyreInputEvent.key(nodeID: nil, key: "a", code: "KeyA", isDown: true, modifiers: [])
        await host.dispatchInput(tabID: session.id, event: key)
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    private func settle() async {
        // The answer to a question does not wait in the queue of the client.
        #expect(await waitUntil { self.session.dialogAnswers.isEmpty })
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
    }

    func run(_ step: Fixture, place: Comment) async throws {
        // If the user is asked first, the server only answers in the next step.
        if let responses = try step.optional("answers", as: [[String: Any]].self)?.map({ try Fixture($0).answer() }) {
            answers.next.withLock { $0 = responses }
        }
        if step.has("user") {
            try await user(step, place: place)
        } else if step.has("script") {
            try script(step)
        } else if step.has("app") {
            try await app(step)
        } else {
            host.advanceClock(by: .milliseconds(try step.int("time_passes_ms")))
        }

        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            switch try message.int("event_kind") {
            case 2:
                (index, url, hasFailed) = (try message.int("entry_index"), try message.url("url"), false)
                pageOfEngine = nil
            case 3:
                isAsked = true
                comeBack()
            case 5:
                hasFailed = true
                comeBack()
            case 11: isAsked = false
            case 15: asker = try message.entry("entry_index")
            case 16: isClosed = true
            default: break
            }
        }
        if isClosed {
            if let closing { #expect(await closing.value, place) }
            #expect(await waitUntil { self.session.isInvalidated && self.engine.session(for: self.session.id) == nil }, place)
            return
        }
        if let closing, !isAsked, step.has("accepted") {
            #expect(await !closing.value, place)
            self.closing = nil
        }
        await settle()
        #expect(session.navigation.entryThatCanAsk == asker, place)
        #expect(showsItsPage, "\(place): \(session.navigation.activeURL?.absoluteString ?? "nothing")")
        #expect(session.pageURL == pageOfEngine?.url ?? url, place)
        entries[url] = session.navigation.topEntry
        #expect(session.page(for: session.navigation.topEntry).isFrozen == (pageOfEngine != nil), place)
        #expect(session.activeDialog?.kind == (isAsked ? .leavePage : nil), place)
        #expect((session.lastNavigationError != nil) == hasFailed, place)
    }

    /// If the client is ahead of the engine, it shows the page again that the user has left.
    private func comeBack() {
        if let pageOfEngine { (index, url) = pageOfEngine }
        pageOfEngine = nil
    }

    private func user(_ step: Fixture, place: Comment) async throws {
        switch try step.string("user") {
        case "answers":
            isAsked = false
            session.respondToDialog(try step.bool("accepted") ? .accepted(text: nil) : .dismissed)
        case "follows_a_link":
            if step.has("while_it_loads") { try sendForm(whileItLoads: step.object("while_it_loads")) }
            let isPush = try step.int("presentation_hint") == 1
            let link = try node(isPush ? "push" : "in place")
            host.emitOps(tabID: session.id, ops: [
                .setAttribute(nodeID: link, name: isPush ? "destination" : "NavigateUri", value: try step.string("url")),
            ])
            session.activate(link)
        case "sends_the_form":
            try nameTarget(of: step)
            session.activate(try node("send"))
        case "goes_back":
            let goal = index - (try step.int("by"))
            let pages = [session.navigation.rootEntry] + session.navigation.path
            guard let position = pages.firstIndex(where: { $0?.entryIndex == goal }) else {
                // The native page in front stands for both entries. An app can have a button for that.
                return session.goBack()
            }
            let stack = FyreStackID.client(from: 0)
            session.setStackItems(Array(session.stackItems(in: stack).prefix(position)), in: stack)
            // The engine has had no time to answer yet.
            #expect(try showsItsPage == step.bool("client_waits"), place)
            guard try !step.bool("client_waits") else { break }
            pageOfEngine = pageOfEngine ?? (index, url)
            index = goal
            url = entries.values.first { $0.entryIndex == index }?.url ?? url
        case "goes_to_another_stack": session.returnToEntry(.init(entry: try #require(entries[try step.url("url")]), left: []))
        case "reloads": session.reload()
        case "types": await touch()
        case "closes_the_window":
            let mustAsk = session.leaving.canAsk
            #expect(try mustAsk == step.bool("client_waits"), place)
            closing = Task { [engine, session] in await engine.closeTab(session, promptUnload: true) }
            #expect(await waitUntil { self.session.leaving.isClosing || !mustAsk }, place)
        case let action: throw Fixture.Problem.field("user", in: action)
        }
    }

    /// The next page has a script that sends its form right away.
    private func sendForm(whileItLoads step: Fixture) throws {
        #expect(try step.string("script") == "form.submit")
        let address = try step.string("url")
        let page = Self.page.replacing(#"method="post""#, with: #"method="post" action="\#(address)""#)
        answers.next.withLock { $0 = [.vml(page)] }
        host.onPageEvent { [weak host] tabID, name in
            guard name == "load", let form = host?.currentRoot(for: tabID)?.formWithAddress else { return false }
            host?.runScript("submit", on: form.id, in: tabID)
            return false
        }
    }

    private func script(_ step: Fixture) throws {
        switch try step.string("script") {
        case "addEventListener": try listen(step)
        case "removeEventListener": host.runScript("removeEventListener", ["beforeunload"], in: session.id)
        case "form.submit":
            try nameTarget(of: step)
            host.runScript("submit", on: try node("form"), in: session.id)
        case "history.go": host.runScript("history.go", ["\(try step.int("by"))"], in: session.id)
        case let method:
            host.runScript(method, try step.optional("url").map { [$0] } ?? [], in: session.id)
        }
    }

    /// What the client does without the user.
    private func app(_ step: Fixture) async throws {
        switch try step.string("app") {
        case "closes_the_window": await engine.closeTab(session)
        case "retries": session.retry(isFromUser: false)
        case "goes_through_the_history": session.goHistory(delta: try step.int("by"))
        case "opens": session.navigate(to: try step.url("url"), presentationHint: try step.choice("presentation_hint", of: Self.hints))
        case let action: throw Fixture.Problem.field("app", in: action)
        }
    }

    private func nameTarget(of step: Fixture) throws {
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: try node("form"), name: "action", value: try step.string("url")),
        ])
    }

    private func node(_ id: String) throws -> FyreNodeID {
        try #require(session.store.root?.descendant(withID: id)?.id)
    }
}

private extension FyreSubtreeNode {
    var formWithAddress: FyreSubtreeNode? {
        attributes["action"] != nil ? self : children.lazy.compactMap(\.formWithAddress).first
    }
}

extension Fixture {
    /// An entry in the history. The engine writes -1 for none.
    func entry(_ name: String) throws -> Int? {
        let index = try int(name)
        return index < 0 ? nil : index
    }

    /// What a server answers.
    func answer() throws -> FyreRouteResponse {
        var headers = try get("headers", as: [String: String].self)
        return FyreRouteResponse(
            status: try int("status"),
            contentType: headers.removeValue(forKey: "Content-Type") ?? "",
            location: headers.removeValue(forKey: "Location"),
            headers: headers,
            body: try has("body_hex") ? bytes("body_hex") : Data(string("body").utf8)
        )
    }
}
