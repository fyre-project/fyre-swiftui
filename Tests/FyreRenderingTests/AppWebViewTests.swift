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
    /// A page with a web view, and what the engine hears of it. Without `next`, the web view fills the page.
    @MainActor
    private final class Page {
        let session: FyreTabSession
        let window: HostedWindow<AnyView>
        private let engine: FyreEngine
        private let heard: Heard

        private final class Heard: Sendable { let events = Mutex<[String]>([]) }

        var events: [String] { heard.events.withLock(\.self) }

        /// `style` is for the web view, `around` for the element around it, and `next` is what stands below it.
        /// Without `loadsWebsite`, the web view is only placed in the window and loads no page.
        init(style: String = "", around: String = "", next: String = "", loadsWebsite: Bool = true) async throws {
            let registry = FyreElementRegistry.standard()
            registry.registerView("SignIn") { _ in WebsiteView(loadsWebsite: loadsWebsite) }
            let host = LocalVMLMockHost(), heard = Heard()
            host.registerRoute("/", vml: "<VStack spacing=\"0\" style=\"\(around)\"><SignIn style=\"\(style)\"/>\(next)</VStack>")
            engine = FyreEngine(host: host, registry: registry)
            session = try await engine.openTab(url: URL(string: "https://app.example/"))
            self.heard = heard
            host.onInput { _, _, event in
                let name = if case .customEvent(_, let name, _, _) = event { name } else { "\(event)" }
                heard.events.withLock { $0.append(name) }
            }
            let session = session
            #expect(await waitUntil { session.hasRenderedBody })
            // The window is in the background. Without this, no gesture in it hears of the first click, and the tests would prove nothing.
            window = HostedWindow(AnyView(FyreView(session: session).allowsWindowActivationEvents()), size: CGSize(width: 320, height: 240))
            window.ignoreSafeArea()
            if loadsWebsite {
                // Starting WebKit's helper processes for the first time can take nearly 30 seconds in a busy simulator.
                #expect(await waitUntil(timeout: .seconds(60)) { title == "Ready" })
            } else {
                #expect(await waitUntil { isReady })
            }
        }

        /// Whether the web view and the client's window recognizer are in the window and laid out.
        private var isReady: Bool {
            guard window.hasAppeared, let webView, webView.window != nil, !webView.bounds.isEmpty else { return false }
            #if os(macOS)
            return true
            #else
            return webView.scrollView.window === webView.window
                && (window.window.gestureRecognizers ?? []).contains { $0.delegate === $0 }
            #endif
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

        /// Waits for the gesture that the style listens to. A click can wait for a second one first.
        func hearsGesture() async -> Bool { await waitUntil(timeout: .seconds(1), minimumChecks: 0) { events.contains("heard") } }

        func close() async {
            window.close()
            await engine.shutdown()
        }
    }

    #if os(macOS)
    /// The app of the tests is in the background. There, the first click on a web view only brings the app to the front.
    private func takeFirstClick(in view: NSView) {
        let accepts: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        class_replaceMethod(type(of: view), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(accepts), "c@:@")
    }

    @Test("The page hears no key and no place of the pointer from the website", arguments: [
        "", "onKeyPress(phases: .all, action: heard)", "onKeyPress(.escape, action: heard)", "onModifierKeysChanged(heard)", "onExitCommand(perform: heard)",
        "onContinuousHover(perform: heard)",
    ])
    func userInside(style: String) async throws {
        let page = try await Page(style: style, around: style), view = try #require(page.webView)
        page.window.send(.keyDown, typing: "b", keyCode: 11)
        #expect(await waitUntil { page.events.contains { $0.contains("KeyB") } }, "Before that, the page hears a key")
        let before = page.events.count
        takeFirstClick(in: view)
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

    /// What the user does with a mouse or a trackpad, and how a page listens to it.
    enum Gesture: String, CaseIterable {
        case click = "onTapGesture(perform: heard)"
        case placedClick = "onTapGesture(coordinateSpace: .local, perform: heard)"
        case doubleClick = "onTapGesture(count: 2, perform: heard)"
        case simultaneousClick = "simultaneousGesture(TapGesture().onEnded(heard))"
        case priorityClick = "highPriorityGesture(TapGesture().onEnded(heard))"
        case drag = "simultaneousGesture(DragGesture(minimumDistance: 0).onChanged(heard).onEnded(heard))"
        case longPress = "onLongPressGesture(minimumDuration: 0.3, perform: heard, onPressingChanged: heard)"
        case simultaneousLongPress = "simultaneousGesture(LongPressGesture(minimumDuration: 0.3).onEnded(heard))"
        case pinch = "simultaneousGesture(MagnifyGesture().onChanged(heard).onEnded(heard))"
        case turn = "simultaneousGesture(RotateGesture().onChanged(heard).onEnded(heard))"

        @MainActor
        func make(at point: NSPoint, in window: HostedWindow<some View>) async {
            switch self {
            case .pinch: window.pinch(at: point)
            case .turn: window.pinch(at: point, .rotate)
            case .longPress, .simultaneousLongPress:
                await waitUntilPressCanLast()
                window.send(.leftMouseDown, at: point)
                _ = await waitUntil(timeout: .milliseconds(700), minimumChecks: 0) { false }
                window.send(.leftMouseUp, at: point)
            case .drag:
                window.send(.leftMouseDown, at: point)
                for x in [10, 20] as [CGFloat] { window.send(.leftMouseDragged, at: NSPoint(x: point.x + x, y: point.y)) }
                window.send(.leftMouseUp, at: NSPoint(x: point.x + 20, y: point.y))
            case .doubleClick, .click, .placedClick, .simultaneousClick, .priorityClick:
                for count in 1...(self == .doubleClick ? 2 : 1) {
                    window.send(.leftMouseDown, at: point, clickCount: count)
                    window.send(.leftMouseUp, at: point, clickCount: count)
                }
            }
        }
    }

    @Test("The page hears no gesture in the website, but each one next to it, also right after that", arguments: Gesture.allCases, [true, false])
    func gesture(_ gesture: Gesture, isAround: Bool) async throws {
        let page = try await Page(
            style: "frame(height: 120)" + (isAround ? "" : ".\(gesture.rawValue)"), around: isAround ? gesture.rawValue : "",
            next: "<Rectangle style=\"frame(height: 120).\(isAround ? "opacity(1)" : gesture.rawValue)\"/>"
        )
        let view = try #require(page.webView)
        takeFirstClick(in: view)
        let inside = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), nextToIt = NSPoint(x: inside.x, y: inside.y - 120)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp] { page.window.send(type, at: inside) }
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -40, wheel2: 0, wheel3: 0))
        // Without a window, AppKit counts from the bottom of the screen, and the event from its top.
        wheel.location = CGPoint(x: inside.x, y: try #require(NSScreen.screens.first).frame.height - inside.y)
        let turn = try #require(NSEvent(cgEvent: wheel))
        // A website that is just there does not hear each turn of the wheel yet.
        #expect(await waitUntil {
            if page.title != "Turned" { page.window.window.sendEvent(turn) }
            return page.title == "Turned"
        })
        await gesture.make(at: inside, in: page.window)
        #expect(!(await page.hearsGesture()), "in the website: \(page.events)")
        await gesture.make(at: nextToIt, in: page.window)
        // On macOS 26, SwiftUI loses the pinches and turns of an element for good once one has begun in a web view inside of it, also in an app
        // without pages.
        let losesIt = if #available(macOS 27, *) { false } else { isAround && [.pinch, .turn].contains(gesture) }
        #expect(await page.hearsGesture() != losesIt, "next to it: \(page.events)")
        await page.close()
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
        let page = try await Page(loadsWebsite: false)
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
        let page = try await Page(style: "onContinuousHover(perform: heard)", loadsWebsite: false)
        #expect(await waitUntil {
            page.window.movePointer(to: CGPoint(x: 160, y: 120))
            return page.events.contains { $0.hasPrefix("hover(") }
        })
        #expect(!page.events.contains("heard"))
        await page.close()
    }
    #endif
    #endif
}

@MainActor
private struct WebsiteView {
    let loadsWebsite: Bool

    private func makeView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        if loadsWebsite {
            view.loadHTMLString("""
            <!doctype html><title>Ready</title><input type="password" style="position: fixed; inset: 0; width: 100%; height: 100%"
              onclick="document.title = 'Clicked'" onwheel="document.title = 'Turned'" oncontextmenu="return false" oninput="document.title = 'Typed ' + value">
            """, baseURL: nil)
        }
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
