import SwiftUI
import FyreCraneMock
import FyreSwiftUI

@main
struct QuickStartApp: App {
    @State private var engine = FyreEngine(host: QuickStartApp.makeServer())

    var body: some Scene {
        WindowGroup {
            FyreView(url: URL(string: "https://app.example/")!, engine: engine)
        }
    }

    /// Stands in for a server. Each page is a text with SwiftUI's views in it.
    private static func makeServer() -> LocalVMLMockHost {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <NavigationStack>
            <List style='navigationTitle("Planets")'>
                <NavigationLink destination="/mars">
                    <Label systemImage="globe">Mars</Label>
                </NavigationLink>
            </List>
        </NavigationStack>
        """)
        host.registerRoute("/mars", vml: """
        <VStack spacing="12" style='navigationTitle("Mars")'>
            <Image systemName="globe" style="font(.system(size: 80)).foregroundStyle(.red)" />
            <Text style="font(.title2).bold()">The fourth planet</Text>
            <Text style="foregroundStyle(.secondary)">A year there takes 687 days.</Text>
        </VStack>
        """)
        return host
    }
}
