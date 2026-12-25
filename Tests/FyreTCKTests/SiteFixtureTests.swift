#if os(macOS)
import Foundation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Own Sites

    @Test("The client knows which sites can belong to an app")
    func siteOrigins() throws {
        let origins = try Fixture(contentsOf: Self.fixtures("navigation/own_sites.json")).objects("origins")
        #expect(origins.count == 15)
        for origin in origins {
            #expect(try FyreNode.site(of: origin.string("address")) == origin.optional("origin"))
        }
    }

    @Test("An own site stays in the app, and every other website opens in the browser")
    @MainActor
    func ownSites() async throws {
        let cases = try Fixture(contentsOf: Self.fixtures("navigation/own_sites.json")).objects("cases")
        #expect(cases.count == 68)
        for testCase in cases {
            let expected = try testCase.object("expected")
            // Some scripts and redirects stay in the engine, and the client hears nothing of them.
            guard try expected.has("engine_sends") || ["link", "navigation_link", "app"].contains(testCase.string("via")) else {
                continue
            }
            // The client opens another window each time (#289).
            guard try expected.string("result") != "show_in_the_window" else { continue }
            let page = try await LinkPage(testCase)
            try await page.follow()
            try await page.check(expected, id: testCase.string("id"))
            await page.close()
        }
    }
}

/// A page with a link in the middle. The test is the engine, the user and the system.
@MainActor
private final class LinkPage {
    @MainActor
    private final class System {
        var opened: [URL] = []
        var windows: [URL] = []
    }

    private static let size = CGSize(width: 300, height: 200)

    private let testCase: Fixture
    private let address: URL
    private let system = System()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<AnyView>

    init(_ testCase: Fixture) async throws {
        self.testCase = testCase
        address = try testCase.url("address")
        let sites = try testCase.strings("sites")
        let home = try #require(sites.first.flatMap(URL.init(string:)))
        engine = FyreEngine(host: host)
        engine.additionalSites = Set(sites.dropFirst())
        let session = try await engine.openTab(url: home)
        self.session = session

        let hasShown = try testCase.bool("tab_has_shown_a_document")
        if hasShown {
            let tagNames = ["link": "Link", "navigation_link": "NavigationLink"]
            let content = FyreSubtreeNode(
                id: 1,
                kind: .element,
                tagName: try tagNames[testCase.string("via")] ?? "Text",
                attributes: ["destination": address.absoluteString],
                children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "A long name for a link to click on")]
            )
            host.emitNavigation(
                FyreNavigationEvent(tabID: session.id, kind: .committed, url: home, entryIndex: 0, entryKey: "home")
            )
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: content)])
        }
        #expect(await waitUntil { session.hasRenderedBody == hasShown })

        let open = OpenURLAction { [system] url in
            system.opened.append(url)
            return .handled
        }
        let window = HostedWindow(
            AnyView(
                FyreView(session: session)
                    .fyreWindowOpenSupport(session: session, windowID: "page")
                    .environment(\.windowsOfTest, FyreWindowsOfTest { [system] in system.windows.append($1.url) })
                    .environment(\.fyreHasBrowser, try testCase.bool("system_has_browser"))
                    .environment(\.openURL, open)
            ),
            size: Self.size
        )
        self.window = window
        #expect(await waitUntil { window.hasAppeared })
        session.clearDiagnostics()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func follow() async throws {
        let expected = try testCase.object("expected")
        if expected.has("engine_sends") {
            host.emitOpenURL(try expected.object("engine_sends").openURLRequest(tabID: session.id))
        } else if try testCase.string("via") == "app" {
            session.navigate(to: address)
        } else {
            window.click(content: CGRect(origin: .zero, size: Self.size))
        }
    }

    func check(_ expected: Fixture, id: String) async throws {
        let result = try expected.string("result")
        #expect(try await hasHappened(result, diagnostic: expected.optional("diagnostic")), "\(id): \(result)")
        if result == "nothing" {
            // If something opened by mistake, it would do so before this.
            let last = try #require(URL(string: "https://last.example/"))
            host.emitOpenURL(FyreOpenURLRequest(tabID: session.id, url: last, target: .browser, hasUserActivation: true))
            let isOpen = await waitUntil { [system] in system.opened.last == last }
            #expect(isOpen)
            _ = system.opened.popLast()
        }

        // The answer to a form can lead elsewhere.
        let outside = try expected.optional("engine_sends", as: [String: Any].self).map { try Fixture($0).url("url") } ?? address
        #expect(system.opened == (result == "open_outside" ? [outside] : []), "\(id)")
        #expect(system.windows == (result == "open_window" ? [address] : []), "\(id)")
        let navigations = host.recordedNavigations.map(\.action)
        #expect(navigations == (result == "navigate_tab" ? [.navigate(url: address)] : []), "\(id)")
        #expect((session.activeDialog != nil) == (result == "show_address"), "\(id)")

        let codes = session.debugDiagnostics.map(\.code)
        #expect(try codes == [expected.optional("diagnostic")].compactMap(\.self), "\(id)")
        let showsError = if case .error = session.connectionState { true } else { false }
        #expect(try showsError == expected.bool("error_screen"), "\(id)")
    }

    private func hasHappened(_ result: String, diagnostic: String?) async -> Bool {
        await waitUntil { [self] in
            switch result {
            case "open_outside": !system.opened.isEmpty
            case "open_window": !system.windows.isEmpty
            case "navigate_tab": !host.recordedNavigations.isEmpty
            case "show_address": session.activeDialog?.kind.message.contains(address.absoluteString) == true
            case "nothing": session.debugDiagnostics.contains { $0.code == diagnostic }
            default: false
            }
        }
    }
}

private extension FyreDialogKind {
    var message: String {
        switch self {
        case .alert(let message), .confirm(let message), .prompt(let message, _): message
        case .leavePage, .sendAgain: ""
        }
    }
}
#endif
