#if os(iOS)
import Combine
import SwiftUI
import Synchronization
import FyreCraneMock
import FyreSwiftUI

/// Links to files that come at once, slowly, or over a connection that breaks, for `FileUITests`.
struct FileTestView: View {
    static let launchArgument = "--file-test"
    private nonisolated static let table = Data("Item,Price\nApple,0.35\nPear,0.40\n".utf8)

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <TabView>
            <Tab title="Files" systemImage="doc" value="files"><NavigationStack>
                <List style="navigationTitle('Files')">
                    <NavigationLink destination="/slow.csv"><Text>Slow File</Text></NavigationLink>
                    <NavigationLink destination="/broken.csv"><Text>Broken File</Text></NavigationLink>
                    <NavigationLink destination="/sheet"><Text>Page With a Sheet</Text></NavigationLink>
                    <NavigationLink destination="/next"><Text>Next Page</Text></NavigationLink>
                </List>
            </NavigationStack></Tab>
            <Tab title="Other" systemImage="star" value="other"><Text>Another tab</Text></Tab>
        </TabView>
        """)
        host.registerRoute("/next", vml: "<List style=\"navigationTitle('Next')\"><Text>Next page</Text></List>")
        host.registerRoute("/sheet", vml: """
        <VStack open="true" style="sheet(isPresented: attr(open), content: :sheet)">
            <Text>Below the sheet</Text>
            <VStack template="sheet">
                <Text>In the sheet</Text>
                <NavigationLink destination="/quick.csv"><Text>Quick File</Text></NavigationLink>
            </VStack>
        </VStack>
        """)
        host.registerDynamicRoute("/quick.csv") { _ in FyreRouteResponse(contentType: "text/csv", body: table) }
        let requests = Mutex(0)
        host.registerDynamicRoute("/broken.csv") { _ in
            let isFirst = requests.withLock { $0 += 1; return $0 == 1 }
            return isFirst
                ? FyreRouteResponse(contentType: "text/csv", body: table.prefix(20), ending: .broken)
                : FyreRouteResponse(contentType: "text/csv", body: table)
        }
        host.registerDynamicRoute("/slow.csv") { [weak host] request in
            Task { await host?.sendSlowly(table, to: request.id) }
            return FyreRouteResponse(contentType: "text/csv", headers: ["Content-Length": "\(table.count)"], ending: .moreFollows)
        }
        return try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/"))
    }
}

private extension LocalVMLMockHost {
    /// Sends two bytes each second, so that a test can go to another page meanwhile.
    func sendSlowly(_ file: Data, to requestID: UInt64) async {
        var start = 0
        for await _ in Timer.publish(every: 1, on: .main, in: .common).autoconnect().values {
            let isLast = start + 2 >= file.count
            switch sendBody(file.dropFirst(start).prefix(2), ending: isLast ? .complete : .moreFollows, to: requestID) {
            case .sent where !isLast: start += 2
            // The client has not said yet where the file goes.
            case .later: break
            case .sent, .closed: return
            }
        }
    }
}
#endif
