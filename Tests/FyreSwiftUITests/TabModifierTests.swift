#if os(macOS)
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport

/// Compares what a page and the same tabs in SwiftUI show.
@MainActor
@Suite("Modifiers of tabs", .oneAtATime)
struct TabModifierTests {
    @Test("A tab has a help text, as in SwiftUI")
    func help() async throws {
        guard #available(macOS 27, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <TabView style="tabViewStyle(.sidebarAdaptable)">
            <Tab title="Inbox" value="inbox" style='help("Your mail")'><Text>Mail</Text></Tab>
            <TabSection header="Folders" style="defaultSectionExpansion(.automatic)">
                <Tab title="Sent" value="sent"><Text>Sent</Text></Tab>
                <Tab title="Junk" value="junk"><Text>Junk</Text></Tab>
            </TabSection>
        </TabView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let size = CGSize(width: 600, height: 400)
        let page = HostedWindow(FyreView(session: session), size: size)
        let expected = HostedWindow(SameTabs(), size: size)

        let isSame = await waitUntil {
            _ = page.draw()
            _ = expected.draw()
            let help = describe(expected)
            return !help.isEmpty && describe(page) == help
        }
        #expect(isSame, "The page has \(page.accessibilityElements)\nSwiftUI has \(expected.accessibilityElements)")

        page.close()
        expected.close()
        await engine.shutdown()
    }

    /// The help texts that VoiceOver finds.
    private func describe<Content: View>(_ window: HostedWindow<Content>) -> [String] {
        window.accessibilityElements.flatMap(\.all).compactMap(\.help)
    }
}

private struct SameTabs: View {
    var body: some View {
        if #available(macOS 27, *) {
            SwiftUI.TabView(selection: .constant("inbox")) {
                SwiftUI.Tab(value: "inbox") {
                    SwiftUI.Text("Mail")
                } label: {
                    SwiftUI.Text("Inbox")
                }
                    .help("Your mail")
                SwiftUI.TabSection("Folders") {
                    SwiftUI.Tab(value: "sent") {
                    SwiftUI.Text("Sent")
                } label: {
                    SwiftUI.Text("Sent")
                }
                    SwiftUI.Tab(value: "junk") {
                    SwiftUI.Text("Junk")
                } label: {
                    SwiftUI.Text("Junk")
                }
                }
                .defaultSectionExpansion(.automatic)
            }
            .tabViewStyle(.sidebarAdaptable)
        }
    }
}
#endif
