#if !os(watchOS)
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Each tab has a stack of its own, and all of them share one history. So a step of a script can lead to a page in another tab (client-spec 9.1).
@MainActor
@Suite("Steps from tab to tab", .oneAtATime)
struct TabHistoryTests {
    @Test("The user sees the page to which a script goes, also if another one was in front of it in its tab (#422)")
    func pageBelowAnother() async throws {
        let app = try await TabbedApp()
        for (page, tab) in [("mail", "inbox"), ("account", "settings"), ("name", "settings")] {
            try app.choose(tab)
            app.session.navigate(to: TabbedApp.url(page), presentationHint: .push)
            #expect(await app.shows(page, in: tab))
        }
        #expect(app.pages(in: "settings") == ["account", "name"])
        try app.choose("inbox")
        #expect(await app.shows("mail", in: "inbox"))

        app.host.runScript("history.go", ["1"], in: app.session.id)
        #expect(await app.shows("account", in: "settings"))
        #expect(app.pages(in: "settings") == ["account"] && app.pages(in: "inbox") == ["mail"])

        // The page that was in front is still in the history.
        app.host.runScript("history.go", ["1"], in: app.session.id)
        #expect(await app.shows("name", in: "settings"))
        #expect(app.pages(in: "settings") == ["account", "name"])
        app.session.setStackItems(app.items(in: "settings").dropLast(), in: try app.stackID("settings"))
        #expect(await app.shows("account", in: "settings"))

        // The next page drops it, and so does everybody else.
        app.session.navigate(to: TabbedApp.url("other"), presentationHint: .push)
        #expect(await app.shows("other", in: "settings"))
        #expect(app.pages(in: "settings") == ["account", "other"])
        #expect(app.session.debugDiagnostics.isEmpty)
        await app.close()
    }

    @Test("A script finds the tab that the user sees, also on the next page, and hears no event for that (#423)", arguments: [nil, FyrePresentationHint.push])
    func tabForScripts(hint: FyrePresentationHint?) async throws {
        let app = try await TabbedApp(selection: "inbox")
        try app.choose("settings")
        app.session.navigate(to: TabbedApp.url("mail"), presentationHint: hint)
        #expect(await app.shows("mail", in: "settings"))
        #expect(await waitUntil { app.selectionForScripts == "settings" })
        // These are from the tap on the page before.
        #expect(app.events == ["input", "change"])

        // The page can still select another one, and the user as well.
        app.host.emitOps(tabID: app.session.id, ops: [
            .setControlState(nodeID: try #require(app.tabView).id, state: .selection(values: ["inbox"]), acknowledgedEditRevision: 0),
        ])
        #expect(await app.shows("mail", in: "inbox"))
        app.session.goBack()
        #expect(await app.shows("start", in: "inbox"))
        #expect(await waitUntil { app.selectionForScripts == "inbox" })
        try app.choose("settings")
        #expect(await app.shows("start", in: "settings"))
        #expect(await waitUntil { app.selectionForScripts == "settings" && app.events == ["input", "change", "input", "change"] })
        #expect(app.session.debugDiagnostics.isEmpty)
        await app.close()
    }

    @Test("If the next page does not have the tab of the user, it shows the one that it has selected itself")
    func missingTab() async throws {
        let app = try await TabbedApp(selection: "inbox")
        try app.choose("settings")
        #expect(await app.shows("start", in: "settings"))
        app.session.navigate(to: TabbedApp.url("without-settings"))
        #expect(await app.shows("without-settings", in: "inbox"))
        #expect(await waitUntil { app.selectionForScripts == "inbox" })
        await app.close()
    }

    #if os(tvOS)
    /// The bar of an Apple TV selects a tab 0.3 seconds after the focus has come to it, also if the app has just selected another one. SwiftUI alone
    /// does that, too, when the user has not seen the tab before. So each try has a new window. It takes a few of them to find the right moment.
    @Test("A tab that a script selects stays, also if the bar was about to select the one before", arguments: [282, 286, 289, 292, 295, 298, 301])
    func tabOfScript(delay: Int) async throws {
        for _ in 1...3 {
            let app = try await TabbedApp(selection: "inbox")
            app.select("settings")
            #expect(await waitUntil { app.tabWithFocus == "settings" })
            // swiftlint:disable:next fixed_wait
            try await Task.sleep(for: .milliseconds(delay))
            app.select("inbox")
            #expect(await app.shows("start", in: "inbox"))
            // What the bar shows, and not only what the client believes. The user has done nothing.
            #expect(app.tabInFront == "inbox" && app.tabWithFocus == "inbox" && app.events.isEmpty)
            await app.close()
        }
    }
    #endif
}

/// An app with two tabs. Each page has a color of its own, in both of them.
@MainActor
private final class TabbedApp {
    private static let colors: [String: (red: UInt8, green: UInt8, blue: UInt8)] = [
        "start": (0, 0, 0), "mail": (255, 0, 0), "account": (0, 255, 0), "name": (0, 0, 255), "other": (255, 255, 0),
        "without-settings": (255, 0, 255),
    ]
    private static let size = CGSize(width: 400, height: 600)

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    private let heard = Heard()

    /// What the pages have heard of their tabs.
    private final class Heard: Sendable {
        let events = Mutex<[String]>([])
    }

    static func url(_ page: String) -> URL { URL(string: "https://fyre.local/\(page)")! }

    /// `selection` is the tab that each page selects itself.
    init(selection: String? = nil) async throws {
        for (page, color) in Self.colors {
            let color = "<Color red='\(color.red / 255)' green='\(color.green / 255)' blue='\(color.blue / 255)' />"
            let names = page == "without-settings" ? ["help", "inbox"] : ["inbox", "settings"]
            let tabs = names.map { "<Tab title='\($0)' value='\($0)'><NavigationStack id='\($0)'>\(color)</NavigationStack></Tab>" }
            host.registerRoute("/\(page)", vml: "<TabView\(selection.map { " selection='\($0)'" } ?? "")>\(tabs.joined())</TabView>")
        }
        host.onPageEvent { [heard] _, name in
            if ["input", "change"].contains(name) { heard.events.withLock { $0.append(name) } }
            return false
        }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.url("start"))
        window = HostedWindow(FyreView(session: session), size: Self.size)
        window.ignoreSafeArea()
        #expect(await shows("start", in: "inbox"))
    }

    private var page: FyreShownPage { session.shownPage(at: session.navigation.topPlace) }
    var tabView: FyreNode? { page.containers.first { $0.tagName == "TabView" } }

    var events: [String] { heard.events.withLock(\.self) }

    /// The tab that is selected for the scripts of the page in front.
    var selectionForScripts: String? {
        guard let page = host.currentRoot(for: session.id), case .selection(let tabs)? = page.first("TabView")?.controlState else { return nil }
        return tabs.first
    }

    func choose(_ tab: String) throws {
        let tabView = try #require(tabView)
        guard TabView.shownTab(of: tabView) != tab else { return }
        session.editControl(tabView.id, state: .selection(values: [tab]), isFinal: true)
        session.userHasChosen(tab: tab, of: tabView)
    }

    /// A script selects this tab.
    func select(_ tab: String) {
        guard let tabView else { return }
        host.emitOps(tabID: session.id, ops: [
            .setControlState(nodeID: tabView.id, state: .selection(values: [tab]), acknowledgedEditRevision: tabView.acknowledgedEditRevision),
        ])
    }

    #if os(tvOS)
    private var bar: UITabBarController? {
        var controllers: [UIViewController] = [window.hosting], index = 0
        while index < controllers.count {
            if let bar = controllers[index] as? UITabBarController { return bar }
            controllers += controllers[index].children
            index += 1
        }
        return nil
    }

    /// The tab that UIKit shows.
    var tabInFront: String? { bar?.selectedIndex == 0 ? "inbox" : bar?.selectedIndex == 1 ? "settings" : nil }

    /// The tab in the bar that has the focus.
    var tabWithFocus: String? {
        (UIFocusSystem.focusSystem(for: window.window)?.focusedItem as? UIView)?.accessibilityLabel
    }
    #endif

    func stackID(_ tab: String) throws -> FyreStackID { .element(try #require(page.navigationStacks.first { $0.explicitID == tab }).viewID) }
    func items(in tab: String) -> [FyreStackItem] { (try? stackID(tab)).map(session.stackItems(in:)) ?? [] }

    /// The pages that the user has opened in this tab.
    func pages(in tab: String) -> [String] {
        items(in: tab).compactMap { if case .page(let entry) = $0 { session.navigation.current(entry).url.lastPathComponent } else { nil } }
    }

    /// Waits until the user sees this page in this tab, and the engine has the same one.
    ///
    /// On an Apple TV, it also waits until nothing moves. Before that, the focus is still on the last tab in the bar, and nobody can choose
    /// another one. If an app selects one then, SwiftUI itself sometimes goes back to the tab with the focus.
    func shows(_ name: String, in tab: String) async -> Bool {
        let color = Self.colors[name]!
        return await waitUntil {
            #if os(tvOS)
            guard !window.isMoving else { return false }
            #endif
            guard session.pageURL == Self.url(name), session.navigation.activeURL == Self.url(name), tabView.flatMap(TabView.shownTab(of:)) == tab else { return false }
            #if os(macOS)
            // A bar that comes makes the window larger.
            window.window.setContentSize(Self.size)
            #endif
            let part = window.draw()?.part(ofRowAt: Self.size.height / 2, red: color.red, green: color.green, blue: color.blue)
            return part.map { $0.upperBound - $0.lowerBound > Self.size.width * 0.8 } == true
        }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

private extension FyreSubtreeNode {
    func first(_ tagName: String) -> FyreSubtreeNode? {
        self.tagName == tagName ? self : children.lazy.compactMap { $0.first(tagName) }.first
    }
}
#endif
