#if os(iOS)
import SwiftUI
import UIKit
import FyreBridge
import FyreSwiftUI

/// A red photo that zooms into a blue page, for `ZoomUITests`. It moves ten times slower than usual, so that the test can
/// take pictures on the way.
struct ZoomTestView: View {
    static let launchArgument = "--zoom-test"

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .background { SlowWindow() }
        .task { session = try? await Self.open() }
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        host.registerRoute("/photos", vml: """
        <NavigationStack>
            <NamespaceContext id="photos">
                <VStack>
                    <Button id="photo" aria-label="Photo" style='buttonStyle(.plain)'>
                        <Rectangle style='fill(Color(red: 1, green: 0, blue: 0)).frame(width: 80, height: 80).matchedTransitionSource(id: "photo", in: photos)' />
                    </Button>
                    <Spacer />
                </VStack>
            </NamespaceContext>
        </NavigationStack>
        """)
        host.registerRoute("/photo", vml: """
        <NavigationStack>
            <NamespaceContext id="photos">
                <Rectangle style='fill(Color(red: 0, green: 0, blue: 1)).ignoresSafeArea().navigationTransition(.zoom(sourceID: "photo", in: photos))' />
            </NamespaceContext>
        </NavigationStack>
        """)
        host.onInput { host, tabID, event in
            guard case .activate = event else { return }
            Task {
                // XCTest does not go on after a tap until nothing moves any more, and the app cannot see when it does.
                // swiftlint:disable:next fixed_wait
                try? await Task.sleep(for: .seconds(3))
                await host.navigate(tabID: tabID, url: URL(string: "https://fyre.local/photo")!)
            }
        }
        return try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/photos"))
    }
}

private struct SlowWindow: UIViewRepresentable {
    final class SlowView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.layer.speed = 0.1
        }
    }

    func makeUIView(context: Context) -> SlowView { SlowView() }
    func updateUIView(_ view: SlowView, context: Context) {}
}
#endif
