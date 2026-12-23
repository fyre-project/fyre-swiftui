#if os(iOS)
import SwiftUI
import FyreBridge
import FyreSwiftUI

/// A page for the login, tabs with a stack in each of them, and a page that covers the tabs, for `StackUITests`. The only
/// button ends the connection.
struct StackTestView: View {
    static let launchArgument = "--stack-test"

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let rows = (1...60).map { "<Text>Row \($0)</Text>" }.joined()
        func tabs(inbox: String) -> String {
            """
            <TabView>
                <Tab title="Inbox" systemImage="tray" value="inbox"><NavigationStack>\(inbox)</NavigationStack></Tab>
                <Tab title="Settings" systemImage="gear" value="settings">
                    <NavigationStack><Text style="navigationTitle('Settings')">Nothing to set</Text></NavigationStack>
                </Tab>
            </TabView>
            """
        }
        host.registerRoute("/", vml: """
        <vml>
            <head><VStack template="disconnected" presentation="replace"><Text>No connection</Text></VStack></head>
            <body><VStack style="navigationTitle('Login')">
                <NavigationLink destination="/home"><Text>Log In</Text></NavigationLink>
                <Button><Text>Go Offline</Text></Button>
            </VStack></body>
        </vml>
        """)
        host.onInput { host, tabID, event in
            if case .activate = event { host.simulateConnectionState(tabID: tabID, state: .disconnected(reason: nil)) }
        }
        host.registerRoute("/home", vml: tabs(inbox: """
        <List style="navigationTitle('Inbox')">
            <TextField prompt="Search" />
            <NavigationLink destination="/mail"><Text>Open Mail</Text></NavigationLink>
            \(rows)
            <NavigationLink destination="/letter"><Text>Open Letter</Text></NavigationLink>
        </List>
        """))
        host.registerRoute("/mail", vml: tabs(inbox: "<Text style=\"navigationTitle('Mail')\">Dear reader</Text>"))
        host.registerRoute("/letter", vml: "<List style=\"navigationTitle('Letter')\"><Text>Dear writer</Text></List>")
        return try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/"))
    }
}
#endif
