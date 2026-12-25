#if (os(macOS) || os(iOS) || os(visionOS)) && canImport(SwiftUI, _version: 8.1)
import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What modifiers that came after iOS 27.0 change, next to the same in SwiftUI.
@MainActor
@Suite("Modifiers of later versions", .oneAtATime)
struct LaterModifierTests {
    #if compiler(>=6.4.4)
    @Test("A scroll view that goes both ways keeps a gesture to one direction as in SwiftUI", arguments: [
        "directional", "disabled",
    ])
    func scrollGestureAxisLock(name: String) async throws {
        guard #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) else { return }
        let lock: ScrollGestureAxisLock = name == "disabled" ? .disabled : .directional
        let size = CGSize(width: 300, height: 300)
        let view = HostedWindow(
            ScrollView([.horizontal, .vertical]) { Color.red.frame(width: 900, height: 900) }
                .scrollGestureAxisLock(lock),
            size: size
        )
        let expected = await waitUntilStill { Self.lock(in: view) }
        #expect(expected != nil)
        view.close()

        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <ScrollView axes="all" style="scrollGestureAxisLock(.\(name))">
            <Color name="red" style="frame(width: 900, height: 900)" />
        </ScrollView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        let page = HostedWindow(FyreView(session: session), size: size)
        defer { page.close() }
        #expect(await waitUntil { Self.lock(in: page) == expected }, "\(String(describing: Self.lock(in: page)))")
        await engine.shutdown()
    }

    /// Whether the scroll view in the window keeps a gesture to one direction, once it is there.
    private static func lock(in window: HostedWindow<some View>) -> Bool? {
        window.layout()
        #if os(macOS)
        var views = [window.window.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let scrollView = view as? NSScrollView { return scrollView.usesPredominantAxisScrolling }
            views += view.subviews
        }
        #else
        var views: [UIView] = [window.window]
        while let view = views.popLast() {
            if let scrollView = view as? UIScrollView { return scrollView.isDirectionalLockEnabled }
            views += view.subviews
        }
        #endif
        return nil
    }
    #endif

    #if os(iOS) && compiler(>=6.4.2)
    @Test("The title of a bar stands where SwiftUI has it", arguments: ["leading", "center"])
    func toolbarTitleAlignment(name: String) async throws {
        guard #available(iOS 27.2, *) else { return }
        try await expectMatch("""
        <NavigationStack>
            <List style="navigationTitle('Title').toolbarTitleDisplayMode(.inline).toolbarTitleAlignment(.\(name))">
                <Text>Row</Text>
            </List>
        </NavigationStack>
        """, size: CGSize(width: 400, height: 600), patience: .seconds(1)) {
            NavigationStack {
                List { Text("Row") }
                    .navigationTitle("Title")
                    .toolbarTitleDisplayMode(.inline)
                    .toolbarTitleAlignment(name == "leading" ? .leading : .center)
            }
        }
    }
    #endif
}
#endif
