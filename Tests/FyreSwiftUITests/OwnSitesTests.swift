#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Which sites belong to an app, and what opens elsewhere. `FyreTCKTests` checks each way to follow an address.
@Suite("The app's own sites", .oneAtATime)
@MainActor
struct OwnSitesTests {
    private static let size = CGSize(width: 300, height: 200)

    /// What the app has given to the system.
    @MainActor
    private final class System {
        var opened: [String] = []

        var action: OpenURLAction {
            OpenURLAction { url in
                self.opened.append(url.absoluteString)
                return .handled
            }
        }
    }

    private let home = URL(string: "https://app.example/")!
    private let shop = URL(string: "https://shop.example/cart")!
    private let news = URL(string: "https://news.example/today")!

    private func makeHost() -> LocalVMLMockHost {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Home</Text>")
        host.registerRoute("/help", vml: "<Text>Help</Text>")
        host.registerRoute("/cart", vml: "<Text>Cart</Text>")
        host.registerRoute("/today", vml: "<Text>News</Text>")
        return host
    }

    @Test("The engine knows the own sites before the first tab opens, and shows no other one")
    func engineKnowsSites() async throws {
        let engine = FyreEngine(host: makeHost())
        // A start before the first address must not leave it out.
        try await engine.start()
        let session = try await engine.openTab(url: home)
        let system = System()
        let window = HostedWindow(FyreView(session: session).environment(\.openURL, system.action), size: Self.size)
        #expect(await waitUntil { window.hasAppeared && session.navigation.activeURL == home })

        session.navigate(to: news)
        #expect(await waitUntil { system.opened == [news.absoluteString] })
        session.navigate(to: shop)
        #expect(await waitUntil { system.opened == [news.absoluteString, shop.absoluteString] })
        #expect(session.navigation.activeURL == home)

        engine.additionalSites.insert("https://SHOP.example:443/")
        session.navigate(to: shop)
        #expect(await waitUntil { session.navigation.activeURL == shop })

        // The first site stays an own one, whatever the app sets.
        engine.additionalSites = []
        session.navigate(to: home)
        #expect(await waitUntil { session.navigation.activeURL == home })
        session.navigate(to: shop)
        #expect(await waitUntil { system.opened.count == 3 })
        #expect(session.navigation.activeURL == home)
        window.close()
        await engine.shutdown()
    }

    @Test("The first address can also come after the first tab")
    func firstAddressInOpenTab() async throws {
        let engine = FyreEngine(host: makeHost())
        let session = try await engine.openTab()
        #expect(!engine.isOwnSite(home.absoluteString))
        session.navigate(to: home)
        #expect(await waitUntil { session.navigation.activeURL == home })
        #expect(engine.isOwnSite(home.absoluteString))
        #expect(!engine.isOwnSite(shop.absoluteString))
        await engine.shutdown()
    }

    @Test("Another website that the app opens goes to the browser, and the engine hears nothing of it")
    func appOpensOtherSite() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: home)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "body"))])
        let system = System()
        let window = HostedWindow(FyreView(session: session).environment(\.openURL, system.action), size: Self.size)
        #expect(await waitUntil { window.hasAppeared && session.store.root != nil })

        session.navigate(to: news)
        #expect(await waitUntil { system.opened == [news.absoluteString] })
        // A path without a site belongs to the page.
        session.navigate(to: URL(string: "/help")!)
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        #expect(host.recordedNavigations.map(\.action) == [.navigate(url: URL(string: "/help")!)])
        #expect(session.debugDiagnostics.isEmpty)
        window.close()
        await engine.shutdown()
    }

    @Test("A tab that the app opens for another website sends it to the browser")
    func tabForOtherSite() async throws {
        let engine = FyreEngine(host: makeHost())
        _ = try await engine.openTab(url: home)
        let session = try await engine.openTab(url: news)
        let system = System()
        let window = HostedWindow(FyreView(session: session).environment(\.openURL, system.action), size: Self.size)
        #expect(await waitUntil { system.opened == [news.absoluteString] })
        #expect(!session.hasRenderedBody)
        #expect(session.lastNavigationError?.contains("news.example") == true)
        window.close()
        await engine.shutdown()
    }

    @Test("The app hears that a site cannot be its own", arguments: ["http://app.example", "app.example", "file:///"])
    func impossibleSite(address: String) async throws {
        let engine = FyreEngine(host: makeHost())
        let events = await captureDiagnostics { engine.additionalSites = [address, "https://shop.example"] }
        #expect(events.map(\.code) == ["FYRE-NAV-004"])
        #expect(engine.isOwnSite("https://shop.example/cart"))
        #expect(!engine.isOwnSite(address))

        var codes: [String] = []
        let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        _ = try? await engine.openTab(url: URL(string: "http://app.example/"))
        #expect(codes.contains("FYRE-NAV-004"))
        await engine.shutdown()
    }

    @Test("A link in a text opens in the browser, also from Markdown", arguments: [
        ("https://news.example/today", "https://news.example/today"),
        ("https://app.example/help", "https://app.example/help"),
        ("help", "https://app.example/help"),
        ("mailto:help@app.example", "mailto:help@app.example"),
        ("file:///etc/hosts", nil),
        ("https://app.example@evil.example/", nil),
    ])
    func linkInText(address: String, expected: String?) async throws {
        let engine = FyreEngine(host: makeHost())
        let session = try await engine.openTab(url: home)
        #expect(await waitUntil { session.navigation.activeURL == home })
        let system = System()
        let text = FyreNode(id: 1, kind: .element, tagName: "Text")

        TextView.linkAction(for: text, session: session, openURL: system.action)(try #require(URL(string: address)))
        #expect(system.opened == [expected].compactMap(\.self))
        #expect(session.debugDiagnostics.map(\.code) == (expected == nil ? ["FYRE-ATTR-001"] : []))
        await engine.shutdown()
    }

    @Test("After the first address has led to another website, a retry opens the first address again")
    func retriesFirstAddress() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: home)
        host.emitOpenURL(FyreOpenURLRequest(tabID: session.id, url: news, target: .browser, hasUserActivation: false))
        #expect(await waitUntil { session.lastNavigationError != nil })
        #expect(session.lastNavigationError?.contains("news.example") == true)

        session.retry()
        #expect(await waitUntil { !host.recordedNavigations.isEmpty })
        // The engine remembers what the app has asked for.
        #expect(host.recordedNavigations.map(\.action) == [.retry(isFromUser: true)])
        await engine.shutdown()
    }

    @Test("With several own sites, a dialog names the one that asks")
    func dialogNamesSite() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: home)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared })
        for (id, title) in [(1, "Alert"), (2, "shop.example")] as [(UInt64, String)] {
            host.emitDialog(FyreDialogRequest(
                id: id, tabID: session.id, origin: "https://shop.example", kind: .alert(message: "Hello")
            ))
            #expect(await waitUntil { Self.texts(in: window.window.attachedSheet).contains("Hello") })
            #expect(Self.texts(in: window.window.attachedSheet).contains(title))
            session.respondToDialog(requestID: id, response: .accepted(text: nil))
            #expect(await waitUntil { window.window.attachedSheet == nil })
            engine.additionalSites = ["https://shop.example"]
        }
        window.close()
        await engine.shutdown()
    }

    private static func texts(in window: NSWindow?) -> [String] {
        var views = [window?.contentView].compactMap(\.self)
        var texts: [String] = []
        while let view = views.popLast() {
            if let field = view as? NSTextField { texts.append(field.stringValue) }
            views += view.subviews
        }
        return texts
    }

    @Test("Without a browser, the address that the user sees stays between the user and the app")
    func addressAlert() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: home)
        let view = FyreView(session: session).environment(\.fyreHasBrowser, false)
        let window = HostedWindow(view, size: Self.size)
        #expect(await waitUntil { window.hasAppeared })

        for address in [news, shop] {
            host.emitOpenURL(FyreOpenURLRequest(tabID: session.id, url: address, target: .browser, hasUserActivation: true))
            #expect(await waitUntil { Self.texts(in: window.window.attachedSheet).contains { $0.contains(address.absoluteString) } })
            session.respondToDialog(.accepted(text: nil))
            #expect(await waitUntil { window.window.attachedSheet == nil })
        }
        // The engine has not asked anything, so it gets no answer.
        await engine.closeTab(session)
        #expect(host.recordedDialogResponses == [])
        window.close()
        await engine.shutdown()
    }
}
#endif
