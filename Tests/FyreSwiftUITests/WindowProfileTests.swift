#if os(macOS)
import Observation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreSwiftUI
import FyreTestSupport

@Observable
@MainActor
private final class Appearance {
    var colorScheme: ColorScheme
    var reduceMotion = false

    init(_ colorScheme: ColorScheme) {
        self.colorScheme = colorScheme
    }
}

private struct PageWindow: View {
    let session: FyreTabSession
    let appearance: Appearance

    var body: some View {
        FyreView(session: session)
            .environment(\.colorScheme, appearance.colorScheme)
            .environment(\._accessibilityReduceMotion, appearance.reduceMotion)
    }
}

/// The style of the page says which media queries match.
@Suite("Every window has a client profile of its own", .oneAtATime)
@MainActor
struct WindowProfileTests {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let url = URL(string: "https://app.example/page")!
    private let narrow = CGSize(width: 300, height: 500)
    private let wide = CGSize(width: 500, height: 300)

    init() {
        host.registerStylesheet("/page.vss", vss: """
        @media (prefers-color-scheme: dark) { #text { bold(); } }
        @media (orientation: portrait) { #text { italic(); } }
        @media (prefers-reduced-motion) { #text { underline(); } }
        """)
        host.registerRoute("/page", vml: """
        <vml><head><link rel="stylesheet" href="/page.vss" /></head><body><Text id="text">Text</Text></body></vml>
        """)
        engine = FyreEngine(host: host)
    }

    @Test("Each page follows its own window, and a change of one leaves the other alone")
    func twoWindows() async throws {
        let first = try await engine.openTab(url: url)
        let second = try await engine.openTab(url: url)
        let firstLook = Appearance(.dark)
        let secondLook = Appearance(.light)
        let firstWindow = HostedWindow(PageWindow(session: first, appearance: firstLook), size: narrow)
        let secondWindow = HostedWindow(PageWindow(session: second, appearance: secondLook), size: wide)
        defer {
            firstWindow.close()
            secondWindow.close()
        }
        #expect(await waitUntil { style(of: first) == ["bold()", "italic()"] && style(of: second) == [] })

        secondLook.colorScheme = .dark
        #expect(await waitUntil { style(of: second) == ["bold()"] })
        #expect(style(of: first) == ["bold()", "italic()"])

        firstLook.colorScheme = .light
        firstLook.reduceMotion = true
        #expect(await waitUntil { style(of: first) == ["italic()", "underline()"] })
        #expect(style(of: second) == ["bold()"])

        for session in [first, second] {
            session.scrollTo(containerNodeID: 1, x: 0, y: 10, animated: true)
            session.reload()
        }
        #expect(first.latestScrollCommand?.animated == false)
        #expect(second.latestScrollCommand?.animated == true)
        #expect(await waitUntil { asked(first, for: "color-scheme=light") && asked(first, for: "orientation=portrait") })
        #expect(await waitUntil { asked(second, for: "color-scheme=dark") && asked(second, for: "orientation=landscape") })
        await engine.shutdown()
    }

    @Test("Two windows that open at once each ask for a page that fits them")
    func firstRequests() async throws {
        let requests = Requests()
        for path in ["/narrow", "/wide"] {
            host.registerDynamicRoute(path) { _, _, accept in
                requests.profiles.withLock { $0[path, default: []].append(accept.profile) }
                return "<Text>Page</Text>"
            }
        }
        let narrowPage = FyreView(url: URL(string: "https://app.example/narrow")!, engine: engine)
        let widePage = FyreView(url: URL(string: "https://app.example/wide")!, engine: engine)
        let narrowWindow = HostedWindow(narrowPage, size: narrow, colorScheme: .dark)
        let wideWindow = HostedWindow(widePage, size: wide)
        defer {
            narrowWindow.close()
            wideWindow.close()
        }

        #expect(await waitUntil { requests.profiles.withLock { $0.count } == 2 })
        let profiles = requests.profiles.withLock { $0 }
        #expect(profiles["/narrow"]?.map(\.colorScheme) == [.dark])
        #expect(profiles["/narrow"]?.map(\.orientation) == [.portrait])
        #expect(profiles["/wide"]?.map(\.colorScheme) == [.light])
        #expect(profiles["/wide"]?.map(\.orientation) == [.landscape])
        await engine.shutdown()
    }

    @Test("A window that shows another page tells that one what it looks like")
    func otherPageInTheWindow() async throws {
        let first = try await engine.openTab(url: url)
        let second = try await engine.openTab(url: url)
        let window = HostedWindow(PageWindow(session: first, appearance: Appearance(.dark)), size: narrow)
        defer { window.close() }
        #expect(await waitUntil { style(of: first) == ["bold()", "italic()"] })

        window.hosting.rootView = HostedRoot(content: PageWindow(session: second, appearance: Appearance(.dark)))
        #expect(await waitUntil { style(of: second) == ["bold()", "italic()"] })
        await engine.shutdown()
    }

    @Test("An app can set the profile of one tab, or of all tabs")
    func setByTheApp() async throws {
        let first = try await engine.openTab(url: url)
        let second = try await engine.openTab(url: url)
        let light = FyreClientProfile(target: .macos, osVersion: "27.0", orientation: .landscape, colorScheme: .light)
        var dark = light
        dark.colorScheme = .dark

        engine.setClientProfile(light)
        first.setClientProfile(dark)
        #expect(await waitUntil { style(of: first) == ["bold()"] && style(of: second) == [] })
        #expect(first.clientProfile == dark)
        #expect(second.clientProfile == light)

        engine.setClientProfile(dark)
        #expect(await waitUntil { style(of: second) == ["bold()"] })
        let third = try await engine.openTab(url: url)
        #expect(third.clientProfile == dark)
        #expect(await waitUntil { style(of: third) == ["bold()"] })
        await engine.shutdown()
    }

    private func style(of session: FyreTabSession) -> [String]? {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == "text" { return node.resolvedStyleStatements ?? [] }
            nodes += node.children
        }
        return nil
    }

    /// Whether the last request of the page said `parameter`.
    private func asked(_ session: FyreTabSession, for parameter: String) -> Bool {
        host.lastRequestAcceptHeader(for: session.id)?.contains(parameter) == true
    }
}

private final class Requests: Sendable {
    let profiles = Mutex<[String: [FyreClientProfile]]>([:])
}
#endif
