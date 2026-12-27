#if !os(watchOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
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
}

/// An app with two tabs. Each page has a color of its own, in both of them.
@MainActor
private final class TabbedApp {
    private static let colors: [String: (red: UInt8, green: UInt8, blue: UInt8)] = [
        "start": (0, 0, 0), "mail": (255, 0, 0), "account": (0, 255, 0), "name": (0, 0, 255), "other": (255, 255, 0),
    ]
    private static let size = CGSize(width: 400, height: 600)

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    private let window: HostedWindow<FyreView>

    static func url(_ page: String) -> URL { URL(string: "https://fyre.local/\(page)")! }

    init() async throws {
        for (page, color) in Self.colors {
            let color = "<Color red='\(color.red / 255)' green='\(color.green / 255)' blue='\(color.blue / 255)' />"
            let tabs = ["inbox", "settings"].map { "<Tab title='\($0)' value='\($0)'><NavigationStack id='\($0)'>\(color)</NavigationStack></Tab>" }
            host.registerRoute("/\(page)", vml: "<TabView>\(tabs.joined())</TabView>")
        }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.url("start"))
        window = HostedWindow(FyreView(session: session), size: Self.size)
        window.ignoreSafeArea()
        #expect(await shows("start", in: "inbox"))
    }

    private var page: FyreShownPage { session.shownPage(at: session.navigation.topPlace) }
    private var tabView: FyreNode? { page.containers.first { $0.tagName == "TabView" } }

    func choose(_ tab: String) throws {
        let tabView = try #require(tabView)
        guard TabView.shownTab(of: tabView) != tab else { return }
        session.editControl(tabView.id, state: .selection(values: [tab]))
        session.userHasChosen(tab: tab, of: tabView)
    }

    func stackID(_ tab: String) throws -> FyreStackID { .element(try #require(page.navigationStacks.first { $0.explicitID == tab }).viewID) }
    func items(in tab: String) -> [FyreStackItem] { (try? stackID(tab)).map(session.stackItems(in:)) ?? [] }

    /// The pages that the user has opened in this tab.
    func pages(in tab: String) -> [String] {
        items(in: tab).compactMap { if case .page(let entry) = $0 { session.navigation.current(entry).url.lastPathComponent } else { nil } }
    }

    /// Waits until the user sees this page in this tab, and the engine has the same one.
    func shows(_ name: String, in tab: String) async -> Bool {
        let color = Self.colors[name]!
        return await waitUntil {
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
#endif
