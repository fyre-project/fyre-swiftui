#if !os(watchOS)
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What happens when a page opens an address with `window.open`, or with the `target` of a form (client-spec 9.1).
@MainActor
@Suite("Windows that a page opens", .oneAtATime)
struct WindowTests {
    #if !os(visionOS)
    /// SwiftUI says so on an iPhone, and wherever an app has no windows of SwiftUI that it could open. Then `openWindow` does nothing.
    @Test("In an app with a single window, such as on an iPhone, the tab shows the page itself")
    func singleWindow() async throws {
        let page = try await SingleWindow()
        for address in [SingleWindow.order(1), SingleWindow.order(2)] {
            // Nobody remembers the name either, because there is no window with it.
            page.open(address, named: "print")
            #expect(await waitUntil { page.session.pageURL == address }, "\(String(describing: page.session.pageURL))")
        }
        page.session.goBack()
        #expect(await waitUntil { page.session.pageURL == SingleWindow.order(1) })
        await page.close()
    }

    @Test("An app with a single window, such as on an iPhone, can show the page in another way")
    func fallbackOfApp() async throws {
        var requests: [FyreWindowOpenRequest] = []
        let page = try await SingleWindow { requests.append($0) }
        page.open(SingleWindow.order(1))
        #expect(await waitUntil { requests.map(\.url) == [SingleWindow.order(1)] })
        #expect(page.session.pageURL == SingleWindow.home)
        await page.close()
    }
    #endif

    // MARK: - Windows With a Name

    @Test("All answers with one name come into one window, and back leads to the one before")
    func oneWindow() async throws {
        let shop = try await Shop()
        await shop.sendForm(order: 1)
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        await shop.sendForm(order: 2)
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(2) }, "\(String(describing: shop.address(ofTab: 2)))")
        #expect(shop.windows.count == 1 && shop.engine.session(for: 3) == nil)
        // The page with the form stays as it is.
        #expect(shop.address(ofTab: 1) == Shop.home)

        shop.engine.session(for: 2)?.goBack()
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        await shop.close()
    }

    @Test("The same address loads again, also after the user has gone elsewhere in the window")
    func sameAddressAgain() async throws {
        let shop = try await Shop()
        shop.open(Shop.order(1), named: "print")
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) && shop.loadedOrders == ["1"] })
        shop.open(Shop.order(1), named: "print")
        #expect(await waitUntil { shop.loadedOrders == ["1", "1"] }, "\(shop.loadedOrders)")
        shop.engine.session(for: 2)?.navigate(to: Shop.order(2))
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(2) })
        shop.open(Shop.order(1), named: "print")
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        #expect(shop.windows.count == 1)
        await shop.close()
    }

    @Test("A window that has not opened yet shows the newest address")
    func whileItOpens() async throws {
        let shop = try await Shop()
        for number in 1...3 { shop.open(Shop.order(number), named: "print") }
        #expect(await waitUntil { shop.shownAddresses.contains(Shop.order(3)) })
        #expect(shop.windows.count == 1)
        await shop.close()
    }

    @Test("After the user has closed the window, the next address gets a new one")
    func closedWindow() async throws {
        let shop = try await Shop()
        shop.open(Shop.order(1), named: "print")
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        shop.closeWindows()
        #expect(await waitUntil { shop.engine.session(for: 2) == nil })
        shop.open(Shop.order(2), named: "print")
        #expect(await waitUntil { shop.address(ofTab: 3) == Shop.order(2) })
        await shop.close()
    }

    @Test("Another name, no name and the same name on another website mean other windows")
    func otherWindows() async throws {
        let shop = try await Shop()
        shop.opensWindows = false
        shop.engine.additionalSites = ["https://other.example"]
        let other = try await shop.openTab(URL(string: "https://other.example/")!)
        shop.open(Shop.order(1), named: "print")
        shop.open(Shop.order(1), named: "Print")
        shop.open(Shop.order(1), named: nil)
        shop.open(Shop.order(1), named: nil)
        shop.open(Shop.order(2), named: "print")
        #expect(await waitUntil { shop.requests.count == 5 })
        #expect(Set(shop.requests).count == 4 && shop.requests[4] == shop.requests[0])
        shop.open(Shop.order(1), named: "print", from: other)
        shop.open(Shop.order(2), named: "print", from: other)
        #expect(await waitUntil { shop.requests.count == 7 })
        #expect(Set(shop.requests).count == 5 && shop.requests[6] == shop.requests[5])
        #expect(shop.requests.map(\.url) == [1, 1, 1, 1, 2, 1, 2].map(Shop.order))
        await shop.close()
    }

    @Test("The app gets what a script has written about a new window, whatever it is", arguments: [
        "width=400,height=600", " Width = 400px ; popup,,noopener=0", "",
    ])
    func features(text: String) async throws {
        let shop = try await Shop()
        shop.opensWindows = false
        shop.open(Shop.order(1), named: "print", features: text)
        #expect(await waitUntil { shop.requests.count == 1 })
        #expect(shop.requests.first?.features == (text.isEmpty ? nil : text))
        #expect(shop.requests.first?.targetName == "print")
        await shop.close()
    }

    @Test("A page finds its window again that the system has opened after a restart of the app")
    func restoredWindow() async throws {
        let before = try await Shop()
        before.open(Shop.order(1), named: "print")
        #expect(await waitUntil { before.address(ofTab: 2) == Shop.order(1) })
        let saved = try JSONEncoder().encode(before.requests)
        await before.close()

        let shop = try await Shop()
        try JSONDecoder().decode([FyreWindowOpenRequest].self, from: saved).forEach(shop.showWindow)
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        shop.open(Shop.order(2), named: "print")
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(2) })
        #expect(shop.windows.count == 1)

        let window = try #require(shop.engine.session(for: 2))
        shop.open(Shop.order(3), named: nil, from: window)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: 3) == Shop.order(3) })
        #expect(shop.windowIDs == ["page", "page"])
        await shop.close()
    }

    // MARK: - Windows Out of a Window

    @Test("A page in a window that a page has opened can open further ones, in the same window group")
    func windowOutOfWindow() async throws {
        let shop = try await Shop()
        shop.open(Shop.order(1), named: nil)
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        let window = try #require(shop.engine.session(for: 2))
        shop.open(Shop.order(2), named: "receipt", from: window)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: 3) == Shop.order(2) })
        shop.open(Shop.order(3), named: "receipt", from: window)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: 3) == Shop.order(3) })
        // The page that has opened them stays as it is.
        #expect(shop.address(ofTab: 2) == Shop.order(1) && shop.windows.count == 2)
        #expect(shop.windowIDs == ["page", "page", "page"])
        await shop.close()
    }

    /// Then SwiftUI finds the window group by the type of the value.
    @Test("The app can also open such a window itself, without saying in which window group it is")
    func windowOfApp() async throws {
        let shop = try await Shop()
        shop.showWindow(FyreWindowOpenRequest(url: Shop.order(1)))
        #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        let window = try #require(shop.engine.session(for: 2))
        shop.open(Shop.order(2), named: nil, from: window)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: 3) == Shop.order(2) })
        #expect(shop.windowIDs == [nil])
        await shop.close()
    }

    /// The next page covers the first one there, which knows how to open windows. On an iPhone, SwiftUI then says that the first one has
    /// disappeared. On a Mac, it did not when this was written.
    @Test("In a stack of the app, every page can open a window, also in a window", arguments: [false, true])
    func stackOfApp(isInWindow: Bool) async throws {
        let shop = try await Shop(isInStackOfApp: true)
        if isInWindow {
            shop.open(Shop.order(1), named: nil)
            #expect(await waitUntil { shop.address(ofTab: 2) == Shop.order(1) })
        }
        let id: FyreTabID = isInWindow ? 2 : 1
        let tab = try #require(shop.engine.session(for: id))
        tab.navigate(to: Shop.order(2), presentationHint: .push)
        #expect(await waitUntil { shop.address(ofTab: id) == Shop.order(2) })
        #if !os(macOS)
        #expect(await waitUntil { shop.visibleFirstPages == (isInWindow ? 1 : 0) })
        #endif

        shop.open(Shop.order(3), named: nil, from: tab)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: id + 1) == Shop.order(3) })
        #expect(shop.address(ofTab: id) == Shop.order(2))

        tab.goBack()
        #expect(await waitUntil { shop.address(ofTab: id) == (isInWindow ? Shop.order(1) : Shop.home) })
        shop.open(Shop.order(4), named: nil, from: tab)
        #expect(await waitUntil(timeout: .seconds(10)) { shop.address(ofTab: id + 2) == Shop.order(4) })
        await shop.close()
    }
}

/// A page with a form for the orders of a shop. Its answers go into the window `print`.
///
/// This stands in for SwiftUI, too. There, `openWindow(id:value:)` brings the window with an equal value to the front, and opens
/// a new one only if there is none. The window keeps its first value.
@MainActor
private final class Shop {
    static let home = URL(string: "https://app.example/")!
    static func order(_ number: Int) -> URL { URL(string: "https://app.example/order?number=\(number)")! }

    private final class Server: Sendable { let orders = Mutex<[String]>([]) }

    let engine: FyreEngine
    private(set) var requests: [FyreWindowOpenRequest] = []
    private(set) var windowIDs: [String?] = []
    private(set) var windows: [FyreWindowOpenRequest: HostedWindow<AnyView>] = [:]
    var opensWindows = true
    /// How many windows show the first page in a stack of the app.
    private(set) var visibleFirstPages = 0
    private let isInStackOfApp: Bool
    private var tabs: [(session: FyreTabSession, window: HostedWindow<AnyView>)] = []
    private let host = LocalVMLMockHost()
    private let server = Server()

    init(isInStackOfApp: Bool = false) async throws {
        self.isInStackOfApp = isInStackOfApp
        host.registerRoute("/", vml: """
        <WebForm action="/order" target="print"><VStack>
            <TextField id="number" name="number" /><Button id="show" type="submit">Show</Button>
        </VStack></WebForm>
        """)
        host.registerDynamicRoute("/order") { [server] request in
            let number = request.url.query()?.split(separator: "=").last.map(String.init) ?? ""
            server.orders.withLock { $0.append(number) }
            return .vml("<Text>Order \(number)</Text>")
        }
        engine = FyreEngine(host: host)
        _ = try await openTab(Self.home)
    }

    /// Opens a page with the form in a window of the app.
    func openTab(_ address: URL) async throws -> FyreTabSession {
        let session = try await engine.openTab(url: address)
        let window = window(with: FyreView(session: session).fyreWindowOpenSupport(session: session, windowID: "page"))
        tabs.append((session, window))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        return session
    }

    private var windowsOfTest: FyreWindowsOfTest {
        FyreWindowsOfTest { [weak self] windowID, request in
            self?.requests.append(request)
            self?.windowIDs.append(windowID)
            self?.showWindow(request)
        }
    }

    func showWindow(_ request: FyreWindowOpenRequest) {
        guard opensWindows, windows[request] == nil else { return }
        windows[request] = window(with: FyreView(window: request, engine: engine))
    }

    private func window(with view: some View) -> HostedWindow<AnyView> {
        let content = SwiftUI.Group {
            if isInStackOfApp {
                SwiftUI.NavigationStack {
                    view.onAppear { [weak self] in self?.visibleFirstPages += 1 }
                        .onDisappear { [weak self] in self?.visibleFirstPages -= 1 }
                }
            } else {
                view
            }
        }
        return HostedWindow(AnyView(content.environment(\.windowsOfTest, windowsOfTest)), size: CGSize(width: 300, height: 400))
    }

    func closeWindows() {
        windows.values.forEach { $0.close() }
        windows = [:]
    }

    func close() async {
        closeWindows()
        tabs.forEach { $0.window.close() }
        await engine.shutdown()
    }

    /// The user writes the number of an order, and presses the button of the form.
    func sendForm(order number: Int) async {
        let session = tabs[0].session
        guard let field = session.store.root?.descendant(withID: "number"),
              let button = session.store.root?.descendant(withID: "show") else {
            Issue.record("The form is not there")
            return
        }
        let count = requests.count
        session.editControl(field.id, state: .text(value: "\(number)"), isFinal: true)
        session.activate(button.id)
        #expect(await waitUntil { self.requests.count > count })
    }

    /// A script opens an address with `window.open`.
    func open(_ address: URL, named name: String?, features: String = "", from tab: FyreTabSession? = nil) {
        host.emitOpenURL(FyreOpenURLRequest(
            tabID: (tab ?? tabs[0].session).id, url: address, target: .newWindow, hasUserActivation: true, windowName: name,
            windowFeatures: features
        ))
    }

    /// The address of a tab, once a window shows it.
    func address(ofTab id: FyreTabID) -> URL? {
        engine.session(for: id).flatMap { $0.isMountedInFyreView ? $0.pageURL : nil }
    }

    /// What the tabs of the windows show. If a window has not opened in time for the next address, it begins again with another tab.
    var shownAddresses: [URL] { (2...9).compactMap(address(ofTab:)) }

    var loadedOrders: [String] { server.orders.withLock { $0 } }
}

#if !os(visionOS)
/// The app of the tests has a single window everywhere, except on a Vision Pro.
@MainActor
private final class SingleWindow {
    static let home = URL(string: "https://app.example/")!
    static func order(_ number: Int) -> URL { URL(string: "https://app.example/order/\(number)")! }

    let session: FyreTabSession
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let window: HostedWindow<AnyView>

    init(fallback: (@MainActor (FyreWindowOpenRequest) -> Void)? = nil) async throws {
        for address in [Self.home, Self.order(1), Self.order(2)] {
            host.registerRoute(address.path, vml: "<Text>\(address.path)</Text>")
        }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.home)
        let session = session
        window = HostedWindow(
            AnyView(FyreView(session: session).fyreWindowOpenSupport(session: session, windowID: "page", fallback: fallback)),
            size: CGSize(width: 300, height: 400)
        )
        let window = window
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
    }

    /// A script of the page opens an address with `window.open`.
    func open(_ address: URL, named name: String? = nil) {
        host.emitOpenURL(FyreOpenURLRequest(
            tabID: session.id, url: address, target: .newWindow, hasUserActivation: true, windowName: name
        ))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
#endif
