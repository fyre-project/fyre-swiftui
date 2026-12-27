#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The system often ends an app that waits in the background, and opens its windows again later. As in a browser, nothing is lost then
/// (client-spec 4.4 and 9.1).
@MainActor
@Suite("After a restart", .oneAtATime)
struct RestartTests {
    private static func url(_ path: String) -> URL { URL(string: "https://app.example\(path)")! }

    private static func page(_ title: String) -> String {
        """
        <vml><head><title>\(title)</title></head><body><NavigationStack>
            <VStack style='navigationTitle("\(title)")'><TextField id="field" /><Text>\(title)</Text></VStack>
        </NavigationStack></body></vml>
        """
    }

    private static let pages = ["/home": page("Home"), "/orders": page("Orders"), "/orders/42": page("Order 42"), "/item": page("Item")]

    private func open(_ path: String, as hint: FyrePresentationHint? = .push, in tab: EngineTab) async {
        tab.session.navigate(to: Self.url(path), presentationHint: hint)
        #expect(await waitUntil { tab.session.pageURL == Self.url(path) && !tab.isFrozen })
        await tab.settle()
    }

    @Test("Every page is there again, with what the user has typed. Each one loads when the user goes there")
    func everyPage() async throws {
        let tab = try await EngineTab(pages: Self.pages)
        await open("/orders", in: tab)
        try await tab.type("tea")
        await open("/orders/42", in: tab)
        try await tab.type("cup")

        try await tab.restart()
        #expect(tab.session.navigation.path.map(\.title) == ["Orders", "Order 42"])
        #expect(tab.window.window.title == "Order 42")
        #expect(tab.field?.stringValue == "cup")
        #expect(tab.window.backItem != nil)

        tab.session.setStackItems(tab.session.stackItems(in: .client(from: 0)).dropLast(), in: .client(from: 0))
        #expect(await waitUntil { tab.session.pageURL == Self.url("/orders") && tab.field?.stringValue == "tea" })
        #expect(tab.window.window.title == "Orders")
        tab.session.goBack()
        #expect(await waitUntil { tab.session.pageURL == Self.url("/home") && tab.window.backItem == nil })
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("A sheet is open again, above the page from which the user has opened it", arguments: [FyrePresentationHint.sheet, .fullScreenCover])
    func sheet(hint: FyrePresentationHint) async throws {
        let tab = try await EngineTab(pages: Self.pages)
        func text() -> String? { tab.node("field")?.typedText }
        await open("/orders", in: tab)
        try await tab.type("tea")
        await open("/item", as: hint, in: tab)
        tab.session.editControl(try #require(tab.node("field")).id, state: .text(value: "cup"))
        await tab.host.catchUp(with: tab.session)

        try await tab.restart()
        #expect(await waitUntil { tab.session.pageURL == Self.url("/item") && text() == "cup" })
        #expect(await waitUntil { hint == .fullScreenCover || tab.window.window.attachedSheet != nil })
        #expect(tab.field?.stringValue == "tea")
        tab.session.goBack()
        #expect(await waitUntil { tab.session.pageURL == Self.url("/orders") && text() == "tea" && tab.window.window.attachedSheet == nil })
        #expect(tab.session.navigation.path.map(\.url) == [Self.url("/orders")])
        await tab.close()
    }

    @Test("Several sheets are open again, and each one has its page, so nobody sees an empty one behind another", arguments: [
        FyrePresentationHint.sheet, .fullScreenCover,
    ])
    func sheets(hint: FyrePresentationHint) async throws {
        let tab = try await EngineTab(pages: Self.pages)
        func text() -> String? { tab.node("field")?.typedText }
        func write(_ text: String) async throws {
            tab.session.editControl(try #require(tab.node("field")).id, state: .text(value: text))
            await tab.host.catchUp(with: tab.session)
        }
        func sheetCount() -> Int { sequence(first: tab.window.window as NSWindow, next: \.attachedSheet).dropFirst().count { _ in true } }
        await open("/orders", as: .sheet, in: tab)
        try await write("tea")
        await open("/item", as: hint, in: tab)
        try await write("cup")

        try await tab.restart()
        #expect(await waitUntil { tab.session.pageURL == Self.url("/item") && text() == "cup" && sheetCount() == 2 })
        let below = tab.session.page(for: try #require(tab.session.navigation.modals.first))
        #expect(below.isFrozen && below.root?.descendant(withID: "field")?.typedText == "tea")
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).root?.textContent.contains("Home") == true)
        for (path, last, count) in [("/orders", "tea", 1), ("/home", "", 0)] {
            tab.session.navigation.modals.removeLast()
            #expect(await waitUntil { tab.session.pageURL == Self.url(path) && text() ?? "" == last && sheetCount() == count })
        }
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("The user is in the same tab, and every tab still has its pages")
    func tabs() async throws {
        let names = ["inbox", "settings"]
        let stacks = names.map { "<Tab title='\($0)' value='\($0)'><NavigationStack id='\($0)'><Text>\($0)</Text></NavigationStack></Tab>" }
        let page = "<TabView>\(stacks.joined())</TabView>"
        let tab = try await EngineTab(pages: ["/home": page, "/mail": page, "/profile": page, "/password": page])
        var elements: FyreShownPage { tab.session.shownPage(at: tab.session.navigation.topPlace) }
        func choose(_ name: String) throws {
            let tabView = try #require(elements.containers.first { $0.tagName == "TabView" })
            tab.session.editControl(tabView.id, state: .selection(values: [name]))
            tab.session.userHasChosen(tab: name, of: tabView)
        }
        func pages(in name: String) -> [String] {
            let stack = elements.navigationStacks.first { $0.explicitID == name }.flatMap { tab.session.navigation.innerStack($0.viewID) }
            return stack.map { ([$0.first] + $0.path).map { $0.url.path() } } ?? []
        }
        await open("/mail", in: tab)
        try choose("settings")
        await open("/profile", in: tab)
        await open("/password", in: tab)

        try await tab.restart()
        #expect(elements.navigationStacks.first(where: \.isInSelectedTab)?.explicitID == "settings")
        #expect(pages(in: "inbox") == ["/home", "/mail"] && pages(in: "settings") == ["/mail", "/profile", "/password"])
        try choose("inbox")
        #expect(await waitUntil { tab.session.pageURL == Self.url("/mail") })
        #expect(pages(in: "inbox") == ["/home", "/mail"] && pages(in: "settings") == ["/mail", "/profile", "/password"])
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    /// The tabs are not there when the app ends, because a page without them has come in their place. "Back" would show them again.
    @Test("If a page belongs to a site that the app has given up, only the one in front comes back", arguments: [false, true])
    func siteOfYesterday(isInHiddenTab: Bool) async throws {
        let stacks = ["inbox", "settings"].map { "<Tab title='\($0)' value='\($0)'><NavigationStack id='\($0)'><Text>\($0)</Text></NavigationStack></Tab>" }
        let tabs = "<TabView>\(stacks.joined())</TabView>", terms = URL(string: "https://pay.example/terms")!
        let page = isInHiddenTab ? tabs : Self.page("Page")
        let tab = try await EngineTab(pages: ["/home": page, "/terms": page, "/profile": page, "/orders": Self.page("Orders")])
        tab.engine.additionalSites = ["https://pay.example"]
        tab.session.navigate(to: terms, presentationHint: .push)
        #expect(await waitUntil { tab.session.pageURL == terms && !tab.isFrozen })
        if isInHiddenTab {
            let tabView = try #require(tab.session.store.navigationContainers.first { $0.tagName == "TabView" })
            tab.session.editControl(tabView.id, state: .selection(values: ["settings"]))
            tab.session.userHasChosen(tab: "settings", of: tabView)
            await open("/profile", in: tab)
        }
        await open("/orders", as: isInHiddenTab ? nil : .push, in: tab)
        let saved = try #require(FyreSessionStateRestorer().captureEncodedData(from: tab.session))
        #expect(String(decoding: saved, as: UTF8.self).contains("https://pay.example/terms"))

        // The next version of the app starts without this site.
        try await tab.restart(from: saved)
        #expect(await waitUntil { tab.session.pageURL == Self.url("/orders") })
        tab.session.goBack()
        #expect(await waitUntil { tab.session.pageURL == Self.url("/home") })
        // SwiftUI crashes if a window closes just as its toolbar gets a button.
        await tab.settle()
        await tab.close()
    }

    @Test("Another device only gets the address of the page in front")
    func anotherDevice() async throws {
        let tab = try await EngineTab(pages: Self.pages)
        await open("/orders", in: tab)
        try await tab.type("tea")
        let activity = NSUserActivity(activityType: "dev.fyre.test.browse")
        FyreSessionStateRestorer().advertise(tab.session, in: activity, isEligibleForSearch: true)
        let sent = try #require(activity.userInfo?[FyreRestorableSessionState.userActivityStateKey] as? Data)
        let state = try #require(FyreRestorableSessionState.decode(from: sent))
        #expect(state.currentURL == Self.url("/orders") && state.tab == nil)
        #expect(FyreRestorableSessionState.capture(from: tab.session)?.tab != nil)
        await tab.close()
    }

    // MARK: - Positions

    typealias Container = KeptPageTests.Container

    @Test("The page in front opens where it was left", arguments: Container.allCases)
    func position(container: Container) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        await tab.scroll(by: 1504)
        let row = await tab.firstRow()
        let position = try #require(tab.scrollView?.contentView.bounds.minY)
        #expect(position > 1400)
        try await tab.restart()
        #expect(await waitUntil { abs((tab.scrollView?.contentView.bounds.minY ?? 0) - position) < 50 })
        await tab.settle()
        #expect(await tab.firstRow() == row)
        await tab.close()
    }

    @Test("A list with sections, and a list on a page that also scrolls, open where they were left")
    func nestedContainers() async throws {
        let rows = (0..<200).map { "<Text id='row-\($0)' style='frame(height: 30)'>Row \($0)</Text>" }
        let sections = """
        <List>
            <Section><Text template="header">First</Text>\(rows[..<100].joined())</Section>
            <Section><Text template="header">Second</Text><Group>\(rows[100...].joined())</Group></Section>
        </List>
        """
        let nested = """
        <ScrollView><VStack>
            \(rows[..<20].joined())
            <List id="inner" style="frame(height: 200)">\(rows[20..<180].joined())</List>
            \(rows[180...].joined())
        </VStack></ScrollView>
        """
        for (vml, row) in [(sections, "row-150"), (nested, "row-100")] {
            let tab = try await EngineTab(vml)
            func positions() -> [CGFloat] { tab.window.all(NSScrollView.self).map(\.contentView.bounds.minY) }
            tab.host.emitOps(tabID: tab.session.id, ops: [.scrollIntoView(nodeID: try #require(tab.node(row)).id, anchor: .top)])
            #expect(await waitUntil { positions().allSatisfy { $0 > 100 } })
            await tab.rest()
            let before = positions()
            try await tab.restart()
            #expect(await waitUntil { zip(positions(), before).allSatisfy { abs($0 - $1) < 50 } }, "\(row): \(before)")
            await tab.rest()
            #expect(zip(positions(), before).allSatisfy { abs($0 - $1) < 50 }, "\(row): \(positions()) instead of \(before)")
            await tab.close()
        }
    }

    @Test("A list that still moved when the user left the app is not at its start again", arguments: [Container.list, .form, .table])
    func movingList(container: Container) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        await tab.scroll(by: 500)
        _ = await tab.firstRow()
        // From now on, it never comes to rest.
        let time = StoppedTime()
        tab.session.sleep = time.wait
        await tab.scroll(by: 1500)
        #expect(tab.scrollNode?.firstRow == nil)
        let saved = FyreSessionStateRestorer().captureEncodedData(from: tab.session)
        time.goOn()
        try await tab.restart(from: saved)
        // On a Mac, SwiftUI keeps the old rows of a form and a table for a while. The one from the last rest is better than none.
        let goal: CGFloat = container == .list ? 1600 : 400
        #expect(await waitUntil { (tab.scrollView?.contentView.bounds.minY ?? 0) > goal })
        await tab.close()
    }

    // MARK: - What Does Not Fit, and What Comes Too Early

    @Test("If there are more pages than a window can save, the last ones are there, and all of it fits")
    func manyPages() async throws {
        let tab = try await EngineTab(pages: ["/home": Self.page("Home"), "/page": Self.page("Page")])
        let filter = String(repeating: "a", count: 1000)
        for number in 1...50 { await open("/page?number=\(number)&filter=\(filter)", in: tab) }
        tab.session.editControl(try #require(tab.node("field")).id, state: .text(value: String(repeating: "b", count: 60_000)))
        await tab.host.catchUp(with: tab.session)
        let saved = try #require(FyreSessionStateRestorer().captureEncodedData(from: tab.session))
        #expect(saved.count <= FyreRestorableSessionState.maxEncodedByteCount)

        try await tab.restart(from: saved)
        func number(_ url: URL?) -> Int? { url?.query()?.firstMatch(of: /number=(\d+)/).flatMap { Int($0.1) } }
        let numbers = tab.session.navigation.path.map { number($0.url) }
        #expect(numbers.count > 10 && numbers == (51 - numbers.count...50).map(Int?.init))
        // This long text alone would take all of the room.
        #expect(tab.node("field")?.typedText == "")
        tab.session.goBack()
        #expect(await waitUntil { number(tab.session.pageURL) == 49 })
        tab.session.setStackItems([], in: .client(from: 0))
        #expect(await waitUntil { tab.session.pageURL == Self.url("/home") && tab.session.navigation.path.isEmpty })
        await tab.close()
    }

    @Test("What the engine still says about the first page of the app does not count, and the user can already go back")
    func firstPage() async throws {
        let host = ProgrammaticMockHost(), engine = FyreEngine(host: host)
        engine.additionalSites = ["https://app.example"]
        func show(_ path: String, _ index: Int, in session: FyreTabSession) {
            let body = FyreSubtreeNode(id: 1, kind: .element, tagName: "body", children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", attributes: ["id": path]),
            ])
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: body)])
            host.emitNavigation(FyreNavigationEvent(
                tabID: session.id, kind: .committed, url: Self.url(path), entryIndex: index, entryKey: path, presentationHint: index > 0 ? .push : nil
            ))
        }
        let last = try await engine.openTab()
        for (index, path) in ["/home", "/orders", "/orders/42"].enumerated() { show(path, index, in: last) }
        #expect(await waitUntil { last.navigation.path.count == 2 })
        let saved = FyreSavedTab(history: Data("all of it".utf8), stacks: try #require(last.navigation.saved))

        let session = try await engine.openTab()
        session.restore(saved, orOpen: Self.url("/orders/42"))
        #expect(await waitUntil {
            host.recordedNavigations.last?.action == .restoreTab(saved: Data("all of it".utf8), key: "/orders/42")
        })
        show("/start", 0, in: session)
        host.emitNavigationStart(FyreNavigationStart(tabID: session.id, url: Self.url("/orders/42"), entryKey: "/orders/42"))
        #expect(await waitUntil { session.isLoading })
        #expect(session.store.root == nil && session.navigation.path.map(\.entryKey) == ["/orders", "/orders/42"])

        // The user does not wait for the page.
        session.navigation.path.removeLast()
        #expect(await waitUntil {
            host.recordedNavigations.last?.action == .returnToEntry(key: "/orders", url: Self.url("/orders"), left: ["/orders/42"])
        })
        show("/orders", 1, in: session)
        #expect(await waitUntil { session.store.root?.descendant(withID: "/orders") != nil && session.navigation.path.count == 1 })
        #expect(session.pageURL == Self.url("/orders"))
        await engine.shutdown()
    }
}

/// On a Mac, `scenePhase` changes neither when another app comes to the front nor when this one quits, nor when other windows cover the page.
@MainActor
@Suite("When the user leaves an app on a Mac", .oneAtATime)
struct AppOnMacTests {
    /// Notes in which order the engine hears what.
    private final class Listener: HostInFront, Sendable {
        let inner = LocalVMLMockHost()
        let heard = Mutex<[String]>([])
        let saved = Mutex<Data>(Data())
        /// The engine only finishes to write when this ends.
        let disk = AsyncStream<Void>.makeStream()

        init(isStuck: Bool) {
            if !isStuck { disk.continuation.finish() }
        }

        func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {
            if case .editControl = event { heard.withLock { $0.append("input") } }
            await inner.dispatchInput(tabID: tabID, event: event)
        }

        func setVisibility(tabID: FyreTabID, visible: Bool) async {
            heard.withLock { $0.append(visible ? "visible" : "hidden") }
            await inner.setVisibility(tabID: tabID, visible: visible)
        }

        func flushStorage() async {
            heard.withLock { $0.append("write") }
            for await _ in disk.stream {}
        }

        func saveTab(tabID: FyreTabID, maxBytes: Int) -> Data {
            let bytes = inner.saveTab(tabID: tabID, maxBytes: maxBytes)
            saved.withLock { $0 = bytes }
            return bytes
        }

        func hasSaved(_ text: String) -> Bool { String(decoding: saved.withLock(\.self), as: UTF8.self).contains(text) }
    }

    @MainActor
    private struct App {
        let host: Listener
        let engine: FyreEngine
        let session: FyreTabSession
        let window: HostedWindow<AnyView>
        /// Where the app says what happens to it. Nobody else in this process may hear that it ends.
        let center: NotificationCenter

        var field: FyreNode { get throws { try #require(session.store.root?.descendant(withID: "field")) } }

        init(isStuck: Bool = false) async throws {
            center = NotificationCenter()
            FyreAppObserver.center = center
            host = Listener(isStuck: isStuck)
            host.inner.registerRoute("/home", vml: #"<VStack><TextField id="field" /></VStack>"#)
            engine = FyreEngine(host: host)
            session = try await engine.openTab(url: URL(string: "https://app.example/home"))
            // Without a scene around it, a view takes the app for one in the background.
            let view = FyreView(session: session).fyreStateRestoration(session: session).environment(\.scenePhase, .active)
            window = HostedWindow(AnyView(view), size: CGSize(width: 320, height: 400))
            #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
            #expect(await waitUntil { host.heard.withLock { $0.last } == "visible" })
            host.heard.withLock { $0 = [] }
        }

        func close() async {
            FyreAppObserver.center = .default
            host.disk.continuation.finish()
            window.close()
            await engine.shutdown()
        }

        /// The app says that it quits, as AppKit does: outside of any task. Returns how long that has taken.
        func quit() async -> Duration {
            await withCheckedContinuation { done in
                RunLoop.main.perform { [center] in
                    let start = ContinuousClock.now
                    center.post(name: NSApplication.willTerminateNotification, object: nil)
                    done.resume(returning: ContinuousClock.now - start)
                }
            }
        }
    }

    @Test("A moment after the user has typed, the window is saved. When the app quits, it is too late for that")
    func typing() async throws {
        let app = try await App()
        app.session.editControl(try app.field.id, state: .text(value: "a cup of tea"))
        #expect(await waitUntil { app.host.hasSaved("a cup of tea") })
        await app.close()
    }

    @Test("When another app comes to the front, the window is saved and the storage is written")
    func anotherApp() async throws {
        let app = try await App()
        app.host.saved.withLock { $0 = Data() }
        app.center.post(name: NSApplication.willResignActiveNotification, object: nil)
        #expect(await waitUntil { app.host.hasSaved("/home") && app.host.heard.withLock { $0 } == ["write"] })
        await app.close()
    }

    @Test("Before the app is gone, the engine has the last input, the page hears that it is hidden, and the storage is written")
    func quit() async throws {
        let app = try await App()
        app.session.editControl(try app.field.id, state: .text(value: "tea"))
        _ = await app.quit()
        // Nothing can happen after that.
        #expect(app.host.heard.withLock { $0 } == ["input", "hidden", "write"])
        await app.close()
    }

    @Test("An engine that does not finish holds the app for a second, and not longer")
    func stuck() async throws {
        let app = try await App(isStuck: true)
        let time = await app.quit()
        #expect(time > .milliseconds(900) && time < .seconds(30))
        await app.close()
    }

    @Test("A page is hidden while other windows are in front of all of its window")
    func covered() async throws {
        let app = try await App()
        app.window.setCovered(true)
        #expect(await waitUntil { app.host.heard.withLock { $0 } == ["hidden"] })
        app.window.setCovered(false)
        #expect(await waitUntil { app.host.heard.withLock { $0 } == ["hidden", "visible"] })
        await app.close()
    }
}
#endif
