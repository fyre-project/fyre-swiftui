#if os(iOS)
import SwiftUI
import FyreCraneMock
import FyreSwiftUI

/// A form with a `photosPicker`, for `PhotoUITests`. The server says what it has got.
struct PhotoTestView: View {
    static let launchArgument = "--photo-test"

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let picker = "photosPicker(isPresented: attr(choosing), selection: attr(chosen), maxSelectionCount: 3, matching: .images)"
        host.registerRoute("/", vml: """
        <WebForm action="/send" method="post" enctype="multipart/form-data">
            <VStack>
                <Button name="photos" choosing="false" style="\(picker)">Choose Photos</Button>
                <Button type="submit">Send</Button>
            </VStack>
        </WebForm>
        """)
        host.registerDynamicRoute("/send") { request in
            var photos = 0
            var rest = request.body[...]
            while let next = rest.range(of: Data("; filename=\"".utf8)) {
                photos += 1
                rest = rest[next.upperBound...]
            }
            return .vml("<Text>\(photos) photos with \(request.body.count / 1_000) KB</Text>")
        }
        // The script of a page would do this.
        host.onInput { host, tabID, event in
            switch event {
            case .activate(let button):
                host.emitOps(tabID: tabID, ops: [.setAttribute(nodeID: button, name: "choosing", value: "true")])
            case .customEvent(let button, "dismiss", _, _):
                host.emitOps(tabID: tabID, ops: [.setAttribute(nodeID: button, name: "choosing", value: "false")])
            default:
                break
            }
        }
        return try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/"))
    }
}
#endif
