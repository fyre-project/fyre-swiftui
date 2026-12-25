#if !os(watchOS)
import Foundation
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// These modifiers only use what an app can use, too.
@MainActor
@Suite("Modifiers of an app", .oneAtATime)
struct AppModifierTests {
    private enum Tone: String {
        case calm, loud
    }

    private struct Note: ViewModifier {
        let title: Text
        var tint = Color.yellow
        var tone = Tone.calm
        var badge: FyreTemplate?

        func body(content: Content) -> some View {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    title
                    badge
                }
                content
            }
            .padding(tone == .loud ? 24 : 8)
            .background(tint)
        }
    }

    private let registry: FyreElementRegistry = {
        let registry = FyreElementRegistry.standard()
        registry.registerViewModifier("note") { arguments in
            Note(
                title: try arguments.value(at: 0),
                tint: try arguments.valueIfPresent("tint") ?? .yellow,
                tone: try arguments.valueIfPresent("tone") ?? .calm,
                badge: try arguments.valueIfPresent("badge")
            )
        }
        registry.registerViewModifier("closes") { arguments in
            let _: FyreEventName = try arguments.value(at: 0)
            return EmptyModifier()
        }
        registry.registerTextModifier("spaced") { arguments in
            let width: CGFloat = try arguments.value(at: 0)
            return { $0.kerning(width) }
        }
        registry.registerImageModifier("stretched") { _ in { $0.resizable() } }
        registry.registerShapeModifier("half") { _ in { $0.trim(from: 0, to: 0.5) } }
        registry.registerShapeModifier("ring") { arguments in
            let color: Color = try arguments.value(at: 0)
            return { $0.stroke(color, lineWidth: 10) }
        }
        return registry
    }()

    @Test("A modifier of the app draws like the same one in SwiftUI")
    func views() async throws {
        try await expectMatch("""
        <VStack heading="New" style='note(attr(heading), tint: .green, tone: .loud, badge: :mark)'>
            <Image template="mark" systemName="star"/>
            <Rectangle style="frame(width: 80, height: 40)"/>
        </VStack>
        """, registry: registry) {
            VStack { Rectangle().frame(width: 80, height: 40) }
                .modifier(Card(title: "New", isLoud: true) { Image(systemName: "star") })
        }
        try await expectMatch("<Rectangle style='frame(width: 80, height: 40).note(\"New\").border(.red)'/>", registry: registry) {
            Rectangle().frame(width: 80, height: 40).modifier(Note(title: Text("New"))).border(.red)
        }
    }

    /// What `Note` draws around a part of the page.
    private struct Card<Badge: View>: ViewModifier {
        let title: String
        let isLoud: Bool
        @ViewBuilder let badge: Badge

        func body(content: Content) -> some View {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(title)
                    badge
                }
                content
            }
            .padding(isLoud ? 24 : 8)
            .background(.green)
        }
    }

    @Test("There are modifiers for a text, an image and a shape alone")
    func textsImagesAndShapes() async throws {
        try await expectMatch("""
        <VStack spacing="0">
            <Text>One <Text style="spaced(8)">Two</Text></Text>
            <Image systemName="star" style="stretched().frame(width: 90, height: 40)"/>
            <Circle style="half().fill(.red).frame(width: 60, height: 60)"/>
            <Circle style="half().ring(.blue).padding(5).frame(width: 60, height: 60)"/>
        </VStack>
        """, registry: registry) {
            VStack(spacing: 0) {
                Text("One \(Text("Two").kerning(8))")
                Image(systemName: "star").resizable().frame(width: 90, height: 40)
                Circle().trim(from: 0, to: 0.5).fill(.red).frame(width: 60, height: 60)
                Circle().trim(from: 0, to: 0.5).stroke(.blue, lineWidth: 10).padding(5).frame(width: 60, height: 60)
            }
        }
    }

    @Test("The author of the page reads what is wrong with an argument, as with a modifier of SwiftUI", arguments: [
        ("note()", "note: missing required argument '1'"),
        ("note(\"New\", tint: 5)", "note: invalid value for argument 'tint'. could not parse '5' as Color"),
        ("note(\"New\", tone: .shy)", "note: invalid value for argument 'tone'. could not parse '.shy' as Tone"),
        ("note(\"New\", size: 5)", "note: invalid value for argument 'size'. unknown argument label 'size'"),
        ("note(\"New\", \"Old\")", "note: unexpected argument count 2"),
        ("closes(click)", "'click' is a name that the client and the engine use themselves"),
    ])
    func mistakes(style: String, reason: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { if $0.category == .modifier { events.append($0) } }
        defer { FyreDiagnostics.removeObserver(observer) }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: "<Rectangle style='\(style)'/>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { !events.isEmpty })
        #expect(events.map(\.code) == ["FYRE-MOD-002"])
        #expect(events.first?.message.contains(reason) == true, "\(events)")
        window.close()
        await engine.shutdown()
    }

    @Test("A stylesheet can ask for a modifier of the app")
    func supports() async throws {
        try await expectMatch("""
        <vml>
            <head><style>
                @supports (note("New")) { Rectangle { frame(width: 80, height: 40); } }
                @supports (memo("New")) { Rectangle { border(.red, width: 9); } }
            </style></head>
            <body><Rectangle/></body>
        </vml>
        """, registry: registry) {
            Rectangle().frame(width: 80, height: 40)
        }
    }

    @Test("Of two modifiers with one name, the later one comes first, and the other one gets what it refuses")
    func sameName() async throws {
        registry.registerViewModifier("closes") { _ in Note(title: Text("Closed")) }
        try await expectMatch("""
        <VStack>
            <Rectangle style='frame(width: 80, height: 40).closes()'/>
            <Rectangle style='frame(width: 80, height: 40).closes(rowShown)'/>
        </VStack>
        """, registry: registry) {
            VStack {
                Rectangle().frame(width: 80, height: 40).modifier(Note(title: Text("Closed")))
                Rectangle().frame(width: 80, height: 40)
            }
        }
    }
}
#endif
