#if os(iOS)
import SwiftUI
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// Pages that ask before the user leaves them, for `LeavingUITests`: in a tab of their own, and in a stack and on a sheet of the
/// app.
struct LeavingTestView: View {
    static let launchArgument = "--leaving-test"
    /// With this, the script of the page needs some time until it listens.
    private nonisolated static let isSlow = ProcessInfo.processInfo.arguments.contains("--slow-script")
    private nonisolated static let site = URL(string: "https://fyre.local/")!
    private nonisolated static let rows = "<TextField prompt=\"Text\" />" + (1...40).map { "<Text>Row \($0)</Text>" }.joined()
    private nonisolated static let message = "<List style=\"navigationTitle('Message')\">\(rows)</List>"
    /// Without a stack, a sheet has no bar that a finger can pull down.
    private nonisolated static let sheet = "<NavigationStack>\(message)</NavigationStack>"

    @State private var engine = Self.makeEngine()
    @State private var isTabOpen = false
    @State private var isSheetOpen = false

    var body: some View {
        if isTabOpen {
            FyreView(url: Self.site, engine: engine)
        } else {
            NavigationStack {
                List {
                    Button("Tab") { isTabOpen = true }
                    NavigationLink("Page in My Stack") { page("message") }
                    Button("Page on My Sheet") { isSheetOpen = true }
                }
                .navigationTitle("My App")
            }
            .sheet(isPresented: $isSheetOpen) { page("sheet") }
        }
    }

    private func page(_ path: String) -> some View { FyreView(url: Self.site.appending(path: path), engine: engine) }

    private static func makeEngine() -> FyreEngine {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <NavigationStack><NamespaceContext id="start"><List style="navigationTitle('Start')">
            <NavigationLink destination="/message"><Text>Message</Text></NavigationLink>
            <NavigationLink destination="/tabs"><Text>Message in a Tab</Text></NavigationLink>
            <NavigationLink destination="/zoom">
                <Text style='matchedTransitionSource(id: "message", in: start)'>Message That Zooms</Text>
                <ProgressView template="destination" style='navigationTransition(.zoom(sourceID: "message", in: start))' />
            </NavigationLink>
            <Button><Text>Message on a Sheet</Text></Button>
        </List></NamespaceContext></NavigationStack>
        """)
        host.registerRoute("/message", vml: message)
        host.registerRoute("/sheet", vml: sheet)
        host.registerRoute("/zoom", vml: """
        <NavigationStack><NamespaceContext id="start">
            <List style='navigationTitle("Message").navigationTransition(.zoom(sourceID: "message", in: start))'>\(rows)</List>
        </NamespaceContext></NavigationStack>
        """)
        host.registerRoute("/tabs", vml: """
        <TabView>
            <Tab title="Write" systemImage="pencil" value="write"><NavigationStack>\(message)</NavigationStack></Tab>
            <Tab title="Other" systemImage="star" value="other"><Text>Another tab</Text></Tab>
        </TabView>
        """)
        host.onInput { host, tabID, event in
            switch event {
            case .editControl:
                Task {
                    // The app cannot see where the finger of the test is.
                    // swiftlint:disable:next fixed_wait
                    if isSlow { try? await Task.sleep(for: .seconds(4)) }
                    // As in the example of VML 7.4, the page only listens once there is something to lose.
                    host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: tabID)
                }
            case .activate(let nodeID):
                // Links send `activate`, too (#316); only the button opens the sheet.
                guard host.currentRoot(for: tabID)?.node(withID: nodeID)?.tagName == "Button" else { return }
                host.loadVML(sheet, into: tabID, url: site.appending(path: "sheet"), presentationHint: .sheet)
            default: break
            }
        }
        return FyreEngine(host: host)
    }
}

private extension FyreSubtreeNode {
    /// This node, or the one further down, with `id`.
    func node(withID id: FyreNodeID) -> FyreSubtreeNode? {
        var waiting = [self]
        while let node = waiting.popLast() {
            if node.id == id { return node }
            waiting += node.children.reversed()
        }
        return nil
    }
}
#endif
