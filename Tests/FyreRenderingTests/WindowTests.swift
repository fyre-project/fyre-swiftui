#if !os(watchOS)
import Foundation
import SwiftUI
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
            page.open(address)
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
    func open(_ address: URL) {
        host.emitOpenURL(FyreOpenURLRequest(tabID: session.id, url: address, target: .newWindow, hasUserActivation: true))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
#endif
