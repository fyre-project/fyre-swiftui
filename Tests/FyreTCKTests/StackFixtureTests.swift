import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Several Stacks

    @Test("Every stack keeps its pages, whatever happens in the others, and the engine hears which ones the user leaves")
    @MainActor
    func severalStacks() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("navigation/stacks.json")).objects("scenarios")
        #expect(scenarios.count == 21)
        for scenario in scenarios {
            let tab = try await StacksTab()
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab without a window. Its pages have three tabs, each with a stack. The engine is the one of the tests, and the scenario says
/// what the user and the scripts do.
@MainActor
private final class StacksTab {
    private static let hints: [FyrePresentationHint?] = [nil, .push, .replace, .sheet, .fullScreenCover, .popToRoot]
    private static let tabs = ["inbox", "settings", "help"]
    private static let page = """
    <WebForm id="form" method="post"><VStack><TabView>\(tabs.map { tab($0) }.joined())</TabView>\(button)</VStack></WebForm>
    """
    private static let pageWithoutTabs = """
    <WebForm id="form" method="post"><VStack><TextField name="name" />\(links)\(button)</VStack></WebForm>
    """
    private static let button = "<Button id=\"send\" type=\"submit\">Send</Button>"
    private static let links = "<NavigationLink destination=\"/\" /><HyperlinkButton NavigateUri=\"/\" />"

    private static func tab(_ name: String) -> String {
        """
        <Tab value="\(name)"><NavigationStack id="\(name)">
            <TextField name="\(name)" />\(links)
        </NavigationStack></Tab>
        """
    }

    private static let home = URL(string: "https://app.example/")!

    private var host = LocalVMLMockHost()
    private var engine: FyreEngine
    private var session: FyreTabSession
    private let router = Router()
    private var chosenTab = "inbox"
    /// What the client has called since the last step.
    private var calls: [Call] = []
    /// The address of each entry, by its key.
    private var addresses: [String: String] = [:]
    /// The kind of the open question.
    private var question: FyreDialogKind?
    /// The entry of the page that can ask.
    private var asker: Int?
    /// Says whether the tab has closed, once the user has closed the window.
    private var closing: Task<Bool, Never>?

    /// While it is on, a script of the page stops the `click` of each link.
    private final class Router: Sendable {
        let isOn = Mutex(false)
    }

    /// A step of the user, or an entry that no stack shows any more.
    private struct Call: Equatable, CustomStringConvertible {
        let name: String
        let url: String
        var left: [String] = []

        var description: String { "\(name) \(url), left \(left)" }
    }

    init() async throws {
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        session = try await Self.open(engine, host, router)
        await watch()
    }

    private static func open(_ engine: FyreEngine, _ host: LocalVMLMockHost, _ router: Router) async throws -> FyreTabSession {
        for path in ["/", "/mail", "/other", "/profile", "/password", "/reply", "/answer", "/about", "/question", "/order", "/start"] {
            host.registerRoute(path, vml: page)
        }
        host.registerRoute("/login", vml: pageWithoutTabs)
        host.setTime(Date(timeIntervalSince1970: 0))
        host.onPageEvent { [router] _, name in name == "click" && router.isOn.withLock(\.self) }
        return try await engine.openTab(url: home)
    }

    private func watch() async {
        // The client never loses its patience, because the time of the engine does not pass by itself. Shorter waits end.
        session.sleep = { duration in _ = await waitUntil(timeout: .seconds(3600)) { duration < .seconds(2) || Task.isCancelled } }
        #expect(await waitUntil { self.session.navigation.topEntry != nil && self.session.pageURL != nil })
        noteAddress()

        let (follow, forget) = (session.navigation.onMove, session.navigation.onForget)
        session.navigation.onMove = { [weak self] move in
            self?.noteCall("returnToEntry", move.entry.entryKey, left: move.left)
            follow?(move)
        }
        session.navigation.onForget = { [weak self] key in
            self?.noteCall("forgetEntry", key)
            forget?(key)
        }
    }

    func close() async { await engine.shutdown() }

    /// The system ends the app and starts it again. The new one opens its first page before it finds what the old one has saved.
    private func restart() async throws {
        let saved = FyreSessionStateRestorer().captureEncodedData(from: session)
        await engine.shutdown()
        host = LocalVMLMockHost()
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        session = try await Self.open(engine, host, router)
        await watch()
        FyreSessionStateRestorer().restoreIfNeeded(into: session, from: saved, defaultURL: Self.home)
        if let key = session.restoredKey { noteCall("restoreTab", key) }
    }

    private func noteCall(_ name: String, _ key: String, left: [String] = []) {
        calls.append(Call(name: name, url: addresses[key] ?? key, left: left.map { addresses[$0] ?? $0 }))
    }

    private func noteAddress() {
        guard let entry = session.navigation.topEntry else { return }
        addresses[entry.entryKey] = entry.url.absoluteString
    }

    func run(_ step: Fixture, place: Comment) async throws {
        calls = []
        if step.has("user") {
            try await user(step, place: place)
        } else if step.has("script") {
            script(try step.string("script"), try step.optional("url") ?? step.optional("by", as: Int.self).map(String.init))
        } else if step.has("system") {
            try await restart()
        } else if try step.optional("app") == "opens" {
            session.navigate(to: try step.url("url"), presentationHint: try step.choice("presentation_hint", of: Self.hints))
        } else if step.has("app") {
            #expect(try step.string("app") == "says_that_memory_is_critical", place)
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
        } else {
            host.advanceClock(by: .milliseconds(try step.int("time_passes_ms")))
        }

        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            switch try message.int("event_kind") {
            case 3: question = try message.int("kind") == 3 ? .leavePage : .sendAgain
            case 15: asker = try message.entry("entry_index")
            default: break
            }
        }
        if let closing, question == nil {
            #expect(await !closing.value, place)
            self.closing = nil
        }
        // The client can forget a page when it hears of a new one, and the engine answers that, too.
        for _ in 1...2 { await settle() }
        try check(step, place: place)
    }

    private func check(_ step: Fixture, place: Comment) throws {
        let history = try step.object("history")
        let seen = host.queryTabHistory(tabID: session.id)
        #expect(try seen?.urls == history.strings("urls"), place)
        #expect(try seen.map { Int($0.currentIndex) } == history.int("index"), place)
        #expect(try session.pageURL?.absoluteString == history.strings("urls")[history.int("index")], place)
        // While the engine asks whether to send a form again, the user can already see the stack in the other tab.
        #expect(question != nil || session.navigation.activeURL == session.pageURL, place)
        noteAddress()

        let expectedStacks = try step.get("stacks", as: [String: [String]].self)
        #expect(stacks == expectedStacks, place)
        // A script can lead to a page in another tab. A page without tabs shows none.
        chosenTab = try step.string("tab")
        #expect(tabView.flatMap(TabView.shownTab(of:)) == (tabView == nil ? nil : chosenTab), place)
        #expect(try text == step.string("text"), place)
        #expect(session.activeDialog?.kind == question, place)
        #expect(session.navigation.entryThatCanAsk == asker, place)

        let expectedCalls = try step.objects("client_calls").map { call in
            Call(name: try call.string("call"), url: try call.string("url"), left: try call.optional("left") ?? [])
        }
        #expect(calls.filter { $0.name != "forgetEntry" } == expectedCalls.filter { $0.name != "forgetEntry" }, place)
        let forgotten = calls.filter { $0.name == "forgetEntry" }
        #expect(expectedCalls.allSatisfy { $0.name != "forgetEntry" || forgotten.contains($0) }, place)
        // The client can also name an entry that the user has left, but none to which somebody can still come back.
        let known = try Set(history.strings("urls") + expectedStacks.values.joined())
        #expect(known.isDisjoint(with: forgotten.map(\.url)), place)
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    private func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
    }

    // MARK: What happens

    private func user(_ step: Fixture, place: Comment) async throws {
        switch try step.string("user") {
        case "opens":
            let isPush = try step.int("presentation_hint") == 1
            let (tagName, attribute) = isPush ? ("NavigationLink", "destination") : ("HyperlinkButton", "NavigateUri")
            let elements = shownStack?.children ?? page.root.map { Array($0.nodesOfPage.values) } ?? []
            let link = try #require(elements.first { $0.tagName == tagName }, place)
            let address = try step.string("url")
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: link.id, name: attribute, value: address)])
            let hasRouter = try step.optional("by_a_router") == true
            router.isOn.withLock { $0 = hasRouter }
            session.activate(link.id)
            if hasRouter {
                await host.catchUp(with: session)
                script("history.pushState", address)
            }
        case "chooses_a_tab":
            chosenTab = try step.string("tab")
            let tabView = try #require(tabView, place)
            session.editControl(tabView.id, state: .selection(values: [chosenTab]))
            session.userHasChosen(tab: chosenTab, of: tabView)
        case "goes_back":
            let stack = FyreStackID.element(try #require(stack(in: chosenTab), place).viewID)
            let before = stacks
            session.setStackItems(session.stackItems(in: stack).dropLast(try step.int("by")), in: stack)
            // The engine has had no time to answer yet.
            #expect(try (stacks == before) == step.bool("client_waits"), place)
        case "types":
            let field = try #require(field, place)
            session.editControl(field.id, state: .text(value: try step.string("text")))
        case "sends_the_form":
            let form = try #require(session.store.root?.descendant(withID: "form"), place)
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: form.id, name: "action", value: try step.string("url"))])
            session.activate(try #require(session.store.root?.descendant(withID: "send"), place).id)
        case "answers":
            question = nil
            session.respondToDialog(try step.bool("accepted") ? .accepted(text: nil) : .dismissed)
        case "closes_the_window":
            #expect(try session.leaving.canAsk == step.bool("client_waits"), place)
            closing = Task { [engine, session] in await engine.closeTab(session, promptUnload: true) }
        case let action: throw Fixture.Problem.field("user", in: action)
        }
    }

    private func script(_ method: String, _ argument: String?) {
        let arguments = method == "addEventListener" ? ["beforeunload", "preventDefault"] : [argument].compactMap(\.self)
        host.runScript(method, arguments, in: session.id)
    }

    // MARK: What the user sees

    private var page: FyreShownPage { session.shownPage(at: session.navigation.topPlace) }
    private var tabView: FyreNode? { page.containers.first { $0.tagName == "TabView" } }

    private func stack(in tab: String) -> FyreNode? { page.navigationStacks.first { $0.explicitID == tab } }

    /// What each stack shows, from the bottom to the top. An empty one shows what the page in front has there.
    private var stacks: [String: [String]] {
        Dictionary(uniqueKeysWithValues: Self.tabs.map { tab -> (String, [String]) in
            let inner = stack(in: tab).flatMap { session.navigation.innerStack($0.viewID) }
            guard let inner, !inner.path.isEmpty else { return (tab, []) }
            return (tab, ([inner.first] + inner.path).map(\.url.absoluteString))
        })
    }

    /// The stack in the chosen tab, with what it shows.
    private var shownStack: FyreNode? {
        guard let stack = stack(in: chosenTab) else { return nil }
        let inner = session.navigation.innerStack(stack.viewID)
        guard let entry = inner?.path.last ?? inner?.first else { return stack }
        return session.page(for: entry).innerStack(stack.viewID)
    }

    private var field: FyreNode? { shownStack?.children.first { $0.tagName == "TextField" } }
    private var text: String { field?.typedText ?? "" }
}
