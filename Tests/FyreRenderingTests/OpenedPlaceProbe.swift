#if !os(watchOS)
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// PROBE for #303: where a view stands that something opens in a stack, in stock SwiftUI and in the client. On macOS 15, it is not in the
/// middle. It has the same size everywhere, so only its place counts.
@MainActor
@Suite("PROBE the place of an opened view", .oneAtATime)
struct OpenedPlaceProbe {
    enum Root: String, CaseIterable { case text, padding, paddingAndColor, stackWithPadding, emptiesWithPadding, large, whole }
    enum Way: String, CaseIterable { case isPresented, path }

    private static let size = CGSize(width: 400, height: 600)

    @Test("PROBE where it stands")
    func places() async throws {
        var text = ["window \(Self.size)"]
        for way in Way.allCases {
            for root in Root.allCases {
                let places = Places()
                let window = HostedWindow(Stock(root: root, way: way, places: places), size: Self.size)
                let result = await self.place(places, in: window) { places.isOpen = true }
                text.append("stock \(way) \(root): \(result)")
                window.close()
            }
        }
        let look = "underline().buttonStyle(.plain).labelStyle(.iconOnly)"
        for style in ["", "padding(30)", "padding(30).background(.yellow)", "frame(width: 200, height: 200)", look, "\(look).padding(30).background(.yellow)"] {
            for isLink in [true, false] {
                let places = Places()
                let host = LocalVMLMockHost()
                let content = "<Text>First</Text><First /><VStack template='destination'><Box /></VStack>"
                let opener = isLink ? "<NavigationLink id='link'>\(content)</NavigationLink>"
                    : "<VStack id='link' open='false' style='navigationDestination(isPresented: attr(open), destination: :destination)'>\(content)</VStack>"
                host.registerRoute("/page", vml: "<NavigationStack style='\(style)'>\(opener)</NavigationStack>")
                let registry = FyreElementRegistry.standard()
                registry.registerView("Box") { _ in Box(places: places) }
                registry.registerView("First") { _ in First(places: places) }
                let engine = FyreEngine(host: host, registry: registry)
                let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
                #expect(await waitUntil { session.hasRenderedBody })
                let window = HostedWindow(FyreView(session: session), size: Self.size)
                let result = await self.place(places, in: window) {
                    if isLink {
                        session.openLink("link")
                    } else if let node = session.store.root?.descendant(withID: "link") {
                        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "open", value: "true")])
                    }
                }
                text.append("client \(isLink ? "link" : "element") '\(style)': \(result)")
                window.close()
                await engine.shutdown()
            }
        }
        Issue.record("PROBE PLACES\n\(text.joined(separator: "\n"))")
    }

    private func place(_ places: Places, in window: HostedWindow<some View>, after open: () -> Void) async -> String {
        guard await waitUntil(condition: { window.hasAppeared }) else { return "no window" }
        _ = await settledDrawing(patience: .milliseconds(300)) { window.draw() }
        let before = places.first
        open()
        guard await waitUntil(condition: { places.box != nil }) else { return "nothing has opened" }
        _ = await settledDrawing(patience: .seconds(1)) { window.draw() }
        func short(_ frame: CGRect?) -> String {
            frame.map { "x \($0.midX) y \($0.midY) (\($0.width) by \($0.height))" } ?? "none"
        }
        return "opened view in the middle of \(short(places.box)), first page before \(short(before)), after \(short(places.first))"
    }

    @MainActor
    @Observable
    final class Places {
        var isOpen = false
        @ObservationIgnored var box: CGRect?
        @ObservationIgnored var first: CGRect?
    }

    struct Box: View {
        let places: Places

        var body: some View {
            SwiftUI.Color.red.frame(width: 40, height: 48).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places.box = $0 }
        }
    }

    struct First: View {
        let places: Places

        var body: some View {
            SwiftUI.Color.green.frame(width: 10, height: 10).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places.first = $0 }
        }
    }

    struct Stock: View {
        let root: Root
        let way: Way
        @Bindable var places: Places

        var body: some View {
            switch way {
            case .isPresented:
                SwiftUI.NavigationStack { first.navigationDestination(isPresented: $places.isOpen) { SwiftUI.VStack { Box(places: places) } } }
            case .path:
                SwiftUI.NavigationStack(path: path) {
                    first.navigationDestination(for: Int.self) { _ in SwiftUI.VStack { Box(places: places) } }
                }
            }
        }

        private var path: Binding<[Int]> {
            Binding(get: { places.isOpen ? [1] : [] }, set: { places.isOpen = !$0.isEmpty })
        }

        @ViewBuilder private var first: some View {
            let content = SwiftUI.VStack { SwiftUI.Text(verbatim: "First"); First(places: places) }
            switch root {
            case .text: content
            case .padding: content.padding(30)
            case .paddingAndColor: content.padding(30).background(.yellow)
            case .stackWithPadding: SwiftUI.VStack { content }.padding(30)
            case .emptiesWithPadding: SwiftUI.VStack { if !places.isOpen { content } }.padding(30)
            case .large: content.frame(width: 200, height: 200)
            case .whole: content.frame(maxWidth: .infinity, maxHeight: .infinity).background(.yellow)
            }
        }
    }
}
#endif
