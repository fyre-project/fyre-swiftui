#if os(macOS)
import SwiftUI
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// `<HelpLink>` and `<SettingsLink>`. No test presses a link to the help book or the settings, because they open windows.
@MainActor
@Suite("Links to help and settings", .oneAtATime)
struct HelpLinkTests {
    /// What the app has given to the system, in place of the browser of whoever runs the test.
    @MainActor
    private final class Browser {
        var opened: [String] = []

        var action: OpenURLAction {
            OpenURLAction { url in
                self.opened.append(url.absoluteString)
                return .handled
            }
        }
    }

    private let browser = Browser()

    private func show(_ vml: String) async throws -> (FyreTabSession, HostedWindow<AnyView>) {
        let host = LocalVMLMockHost()
        host.registerRoute("/docs/", vml: vml)
        let session = try await FyreEngine(host: host).openTab(url: URL(string: "https://app.example/docs/"))
        let page = AnyView(FyreView(session: session).environment(\.openURL, browser.action))
        let window = HostedWindow(page, size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { window.hasAppeared && session.store.root != nil })
        return (session, window)
    }

    private func buttons(_ elements: [AccessibilityElement]) -> [AccessibilityElement] {
        elements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") || $0.role == "AXLink" }
    }

    private func button(_ window: HostedWindow<AnyView>) async throws -> AccessibilityElement {
        #expect(await waitUntil { !self.buttons(window.accessibilityElements).isEmpty })
        return try #require(buttons(window.accessibilityElements).first)
    }

    /// The button of SwiftUI answers false to VoiceOver for a press that it takes, so only what happens then counts.
    private func press(_ button: AccessibilityElement) { _ = button.press() }

    private func close(_ session: FyreTabSession, _ window: HostedWindow<AnyView>) async {
        window.close()
        await session.engine.shutdown()
    }

    @Test("A press opens the address of `destination` outside of the app, as a `<Link>` does", arguments: [
        ("https://other.example/help", "https://other.example/help"), ("start", "https://app.example/docs/start"),
    ])
    func opens(destination: String, address: String) async throws {
        let (session, window) = try await show(#"<HelpLink destination="\#(destination)" />"#)
        press(try await button(window))
        #expect(await waitUntil { browser.opened == [address] })
        await close(session, window)
    }

    @Test("Without an address that a link may have, the button does nothing, and the page hears why", arguments: [
        #"destination="javascript:alert(1)""#, #"destination="https://ada@other.example""#, #"destination="""#,
    ])
    func refused(attributes: String) async throws {
        let (session, window) = try await show("<HelpLink \(attributes) />")
        let help = try await button(window)
        #expect(!help.isEnabled)
        press(help)
        #expect(await waitUntil { session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" } })
        #expect(browser.opened.isEmpty)
        await close(session, window)
    }

    @Test("Without `destination` and `anchor`, the page fills the button itself, and hears `click` as from a `<Button>`",
          arguments: ["<HelpLink />", #"<HelpLink book="Manual" />"#])
    func action(element: String) async throws {
        let page = try await ControlPage(element, element: "HelpLink")
        let help = try await button(page.window)
        #expect(help.isEnabled)
        press(help)
        #expect(await waitUntil { page.heard.contains { if case .activate(page.node.id) = $0 { true } else { false } } })
        // `book` alone says nothing, so the page hears about it.
        func isTold() -> Bool { page.session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" } }
        if element.contains("book") {
            #expect(await waitUntil { isTold() })
        } else {
            #expect(!isTold())
        }
        await page.close()
    }

    @Test("With `destination` and `anchor`, which no view of SwiftUI takes together, the address counts")
    func both() async throws {
        let (session, window) = try await show(#"<HelpLink destination="https://other.example/" anchor="start" />"#)
        press(try await button(window))
        #expect(await waitUntil { browser.opened == ["https://other.example/"] })
        #expect(await waitUntil { session.debugDiagnostics.contains { $0.code == "FYRE-ATTR-001" } })
        await close(session, window)
    }

    @Test("VoiceOver reads them as the views of SwiftUI", arguments: [
        #"<HelpLink destination="https://app.example/help" />"#, #"<HelpLink anchor="start" />"#, "<HelpLink />",
        "<SettingsLink />", "<SettingsLink>Preferences</SettingsLink>",
    ])
    func accessibility(element: String) async throws {
        let stock: AnyView = switch element {
        case #"<HelpLink anchor="start" />"#: AnyView(SwiftUI.HelpLink(anchor: "start"))
        case "<HelpLink />": AnyView(SwiftUI.HelpLink {})
        case "<SettingsLink />": AnyView(SwiftUI.SettingsLink())
        case "<SettingsLink>Preferences</SettingsLink>": AnyView(SwiftUI.SettingsLink { SwiftUI.Text("Preferences") })
        default: AnyView(SwiftUI.HelpLink(destination: URL(string: "https://app.example/help")!))
        }
        func read(_ window: HostedWindow<AnyView>) -> [String] {
            buttons(window.accessibilityElements).map { "\($0.role) \($0.label ?? "") \($0.isEnabled)" }
        }
        let other = HostedWindow(stock, size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { !read(other).isEmpty })
        let expected = read(other)
        other.close()
        let (session, window) = try await show(element)
        #expect(await waitUntil { read(window) == expected }, "\(expected)")
        await close(session, window)
    }
}
#endif
