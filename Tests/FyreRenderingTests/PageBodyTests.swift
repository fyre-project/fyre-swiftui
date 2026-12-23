#if !os(watchOS)
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// The engine always sends the `<body>` of a page. What it says applies to the whole page.
@MainActor
@Suite("The body of a page", .oneAtATime)
struct PageBodyTests {
    @Test("A <body> without a style adds nothing to the page")
    func plain() async throws {
        try await expectMatch("<vml><body><Text>Hello</Text></body></vml>") { Text("Hello") }
    }

    @Test("Several elements in a <body> look like a <Group> of them")
    func severalElements() async throws {
        let elements = #"<Text>One</Text><Text style="bold()">Two</Text><Rectangle />"#
        let host = LocalVMLMockHost()
        host.registerRoute("/group", vml: "<vml><body><Group>\(elements)</Group></body></vml>")
        let engine = FyreEngine(host: host)
        let group = try await engine.openTab(url: URL(string: "https://app.example/group"))
        #expect(await waitUntil { group.hasRenderedBody })
        try await expectMatch("<vml><body>\(elements)</body></vml>") { FyreView(session: group) }
        await engine.shutdown()
    }

    @Test("The style of a <body> applies to the whole page")
    func style() async throws {
        try await expectMatch("""
        <vml>
            <head><style>body { padding(20); background(.yellow); } :root { foregroundStyle(.blue); }</style></head>
            <body><Text>Hello</Text></body>
        </vml>
        """) {
            Text("Hello").foregroundStyle(.blue).padding(20).background(.yellow)
        }
    }

    @Test("The style of a <body> applies outside of its <NavigationStack>")
    func styleOfStack() async throws {
        try await expectMatch("""
        <vml><body style="font(.largeTitle).padding(20)"><NavigationStack><Text>Hello</Text></NavigationStack></body></vml>
        """) {
            NavigationStack { Text("Hello") }.font(.largeTitle).padding(20)
        }
    }

    @Test("A page speaks the language and writes in the direction of its <body>")
    func language() async throws {
        try await expectMatch("""
        <vml><body lang="de" dir="rtl">
            <HStack><Text>One</Text><Text value="1234.5" format="number" /><Spacer /></HStack>
        </body></vml>
        """) {
            HStack {
                Text("One")
                Text(1234.5, format: .number)
                Spacer()
            }
            .environment(\.locale, Locale(identifier: "de"))
            .environment(\.layoutDirection, .rightToLeft)
        }
    }

    @Test("A direction that does not exist is reported")
    func wrongDirection() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<vml><body dir='up'><Text>Hello</Text></body></vml>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 200, height: 100))
        #expect(await waitUntil { session.debugDiagnostics.map(\.code) == ["FYRE-ATTR-001"] })
        window.close()
        await engine.shutdown()
    }

    @Test("A disabled <body> disables the whole page")
    func disabled() async throws {
        try await expectMatch("""
        <vml><body disabled=""><Button style="buttonStyle(.borderedProminent)">Save</Button></body></vml>
        """) {
            Button("Save") {}.buttonStyle(.borderedProminent).disabled(true)
        }
    }
}
#endif
