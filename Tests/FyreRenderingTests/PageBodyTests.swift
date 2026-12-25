#if !os(watchOS)
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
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

    /// SwiftUI also shows several views in a window like that, on every system.
    @Test("Several elements in a <body> look like a <VStack> of them")
    func severalElements() async throws {
        try await expectMatch("<vml><body><Text>Hello</Text><Text>World</Text></body></vml>") {
            VStack {
                Text("Hello")
                Text("World")
            }
        }
        try await expectMatch("<vml><body><Button>One</Button><Button>Two</Button><Button>Three</Button></body></vml>") {
            VStack {
                Button("One") {}
                Button("Two") {}
                Button("Three") {}
            }
        }
        try await expectMatch("<vml><body><Text>Hello</Text><List><Text>Row</Text></List></body></vml>") {
            VStack {
                Text("Hello")
                List { Text("Row") }
            }
        }
        try await expectMatch("<vml><body><Text>Hello</Text><Spacer /></body></vml>") {
            VStack {
                Text("Hello")
                Spacer()
            }
        }
    }

    @Test("Several elements stand close together in the frame that an app gives a FyreView")
    func frameOfApp() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Hello</Text><Text>World</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        await expectMatch(FyreView(session: session).frame(width: 200, height: 160).border(.red)) {
            VStack {
                Text("Hello")
                Text("World")
            }
            .frame(width: 200, height: 160)
            .border(.red)
        }
        await engine.shutdown()
    }

    @Test("What nobody sees does not count as an element of a <body>")
    func hiddenElements() async throws {
        try await expectMatch("""
        <vml><body>
            <!-- Nothing -->
            <Text hidden="">Hidden</Text>
            <style>Text { bold(); }</style>
            <template><Text>Later</Text></template>
            <List><Text>Row</Text></List>
            <script>1</script>
        </body></vml>
        """) {
            List { Text("Row").bold() }
        }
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

    @Test("Several elements in a <body>, in the stack around them, or in a group around that, share its style", arguments: [
        "<vml><body _><Text>Hello</Text><Text>World</Text></body></vml>",
        "<NavigationStack _><Text>Hello</Text><Text>World</Text></NavigationStack>",
        "<Group _><NavigationStack><Text>Hello</Text><Text>World</Text></NavigationStack></Group>",
    ])
    func styleOfSeveralElements(page: String) async throws {
        try await expectMatch(page.replacing("_", with: "style='padding(20).background(.yellow)'")) {
            VStack {
                Text("Hello")
                Text("World")
            }
            .padding(20)
            .background(.yellow)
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
        #expect(await waitUntil { session.reports.map { $0.prefix(13) } == ["FYRE-ATTR-001"] })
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
