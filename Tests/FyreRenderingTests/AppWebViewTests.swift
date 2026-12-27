#if os(iOS) || os(macOS) || os(visionOS)
import SwiftUI
import Synchronization
import Testing
import WebKit
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A view of the app can hold a web view, and then a page has a website inside of it. What the user does there is nothing for the page, as with an `<iframe>`
/// in a browser. It could be a password for another website.
@MainActor
@Suite("A web view of the app in a page", .oneAtATime)
struct AppWebViewTests {
    /// A page with a web view that fills it, and what the engine hears of it.
    @MainActor
    private final class Page {
        let session: FyreTabSession
        let window: HostedWindow<FyreView>
        private let engine: FyreEngine
        private let heard: Heard

        private final class Heard: Sendable { let events = Mutex<[String]>([]) }

        var events: [String] { heard.events.withLock(\.self) }

        /// `style` is for the web view, and for the element around it.
        init(style: String = "") async throws {
            let registry = FyreElementRegistry.standard()
            registry.registerView("SignIn") { _ in WebsiteView() }
            let host = LocalVMLMockHost(), heard = Heard()
            host.registerRoute("/", vml: "<VStack style=\"\(style)\"><SignIn style=\"\(style)\"/></VStack>")
            engine = FyreEngine(host: host, registry: registry)
            session = try await engine.openTab(url: URL(string: "https://app.example/"))
            self.heard = heard
            host.onInput { _, _, event in
                let name = if case .customEvent(_, let name, _, _) = event { name } else { "\(event)" }
                heard.events.withLock { $0.append(name) }
            }
            let session = session
            #expect(await waitUntil { session.hasRenderedBody })
            window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
            window.ignoreSafeArea()
            #expect(await waitUntil { title == "Ready" })
        }

        var webView: WKWebView? {
            #if os(macOS)
            Self.webView(in: window.hosting)
            #else
            Self.webView(in: window.hosting.view)
            #endif
        }

        #if os(macOS)
        private static func webView(in view: NSView) -> WKWebView? { (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first }
        #else
        private static func webView(in view: UIView) -> WKWebView? { (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first }
        #endif

        /// The website says with its title what it has heard.
        var title: String? { webView?.title }

        func close() async {
            window.close()
            await engine.shutdown()
        }
    }

    #if os(macOS)
    @Test("The page hears no key, no click and no place of the pointer from the website", arguments: [
        "", "onKeyPress(phases: .all, action: heard)", "onKeyPress(.escape, action: heard)", "onModifierKeysChanged(heard)", "onExitCommand(perform: heard)",
        "onContinuousHover(perform: heard)", "onTapGesture(coordinateSpace: .local, perform: heard)",
        "simultaneousGesture(DragGesture(minimumDistance: 0).onChanged(heard))",
    ])
    func userInside(style: String) async throws {
        let page = try await Page(style: style), view = try #require(page.webView)
        page.window.send(.keyDown, typing: "b", keyCode: 11)
        #expect(await waitUntil { page.events.contains { $0.contains("KeyB") } }, "Before that, the page hears a key")
        let before = page.events.count
        // The app of the tests is in the background. There, the first click on a web view only brings the app to the front.
        let accepts: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        class_replaceMethod(type(of: view), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(accepts), "c@:@")
        for x in [150, 160] { page.window.movePointer(to: CGPoint(x: x, y: 120)) }
        page.window.drag(from: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), along: [])
        #expect(await waitUntil { page.title == "Clicked" })
        for (key, code) in [("\u{1B}", 53), ("a", 0)] {
            for type in [NSEvent.EventType.keyDown, .keyUp] { page.window.send(type, typing: key, keyCode: code) }
        }
        #expect(await waitUntil { page.title?.hasPrefix("Typed a") == true })
        await page.close()
        // As with an `<iframe>`, the page hears that the pointer is over the element, but not where.
        #expect(page.events.dropFirst(before).filter { !$0.hasPrefix("hover(") } == [])
    }
    #else
    private final class Touch: UITouch {
        private let place: UIView?
        var state = UITouch.Phase.began
        var time = ProcessInfo.processInfo.systemUptime

        init(on place: UIView?) { self.place = place }

        override var view: UIView? { place }
        override var phase: UITouch.Phase { state }
        override var timestamp: TimeInterval { time }
    }

    @Test("While the user touches the website, the page hears no gesture")
    func touchInside() async throws {
        let page = try await Page()
        let view = try #require(page.webView), window = try #require(view.window)
        func begin(_ touch: Touch) {
            // UIKit asks for each touch before a gesture can begin. The one of the client is its own delegate.
            for recognizer in window.gestureRecognizers ?? [] where recognizer.delegate === recognizer {
                #expect(recognizer.delegate?.gestureRecognizer?(recognizer, shouldReceive: touch) == false)
            }
        }
        #expect(page.session.hearsTouches)
        let inside = Touch(on: view.scrollView)
        begin(inside)
        #expect(!page.session.hearsTouches)
        // SwiftUI tells a tap a little later if there can be a second one.
        inside.state = .ended
        #expect(!page.session.hearsTouches)
        // VoiceOver does not touch anything.
        inside.time -= 2
        #expect(page.session.hearsTouches)
        let another = Touch(on: view)
        begin(another)
        #expect(!page.session.hearsTouches)
        begin(Touch(on: page.window.hosting.view))
        #expect(page.session.hearsTouches)
        await page.close()
    }

    #if os(iOS)
    @Test("The page does not hear where the pointer of an iPad is in the website")
    func pointerInside() async throws {
        let page = try await Page(style: "onContinuousHover(perform: heard)")
        page.window.movePointer(to: CGPoint(x: 160, y: 120))
        #expect(await waitUntil { page.events.contains { $0.hasPrefix("hover(") } })
        #expect(!page.events.contains("heard"))
        await page.close()
    }
    #endif
    #endif
}

@MainActor
private struct WebsiteView {
    private func makeView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString("""
        <!doctype html><title>Ready</title><input type="password" style="position: fixed; inset: 0; width: 100%; height: 100%"
          onclick="document.title = 'Clicked'" oninput="document.title = 'Typed ' + value">
        """, baseURL: nil)
        return view
    }
}

#if os(macOS)
extension WebsiteView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeView() }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
extension WebsiteView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeView() }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
#endif
