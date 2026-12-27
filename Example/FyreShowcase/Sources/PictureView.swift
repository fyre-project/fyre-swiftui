import SwiftUI
import FyreCraneMock
import FyreSwiftUI

/// The page that the README shows next to its pictures. `scripts/screenshots.sh` takes them from here.
struct PictureView: View {
    static let launchArgument = "--picture"

    @State private var engine = FyreEngine(host: PictureView.makeServer())

    var body: some View { FyreView(url: URL(string: "https://garden.example/"), engine: engine) }

    private static func makeServer() -> LocalVMLMockHost {
        let host = LocalVMLMockHost()
        let page = Bundle.main.url(forResource: "garden", withExtension: "vml")
        host.registerRoute("/", vml: page.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
        return host
    }
}
