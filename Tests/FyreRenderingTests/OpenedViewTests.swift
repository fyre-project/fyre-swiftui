#if !os(watchOS)
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What an element opens in front of its page. For SwiftUI, that is another place. For the page, it is still inside of the element.
@MainActor
@Suite("Views that a page opens", .oneAtATime)
struct OpenedViewTests {
    enum Way: String, CaseIterable {
        case link, view, viewInTab, sheet, popover, cover

        static var here: [Way] {
            #if os(macOS)
            allCases.filter { $0 != .cover }
            #elseif os(tvOS)
            allCases.filter { $0 != .popover }
            #else
            allCases
            #endif
        }

        /// The element that opens the view. Only the user opens the one of a link.
        var opener: String {
            let inside = "<Surroundings template='destination' />"
            func element(_ style: String) -> String { "<VStack open='true' style='\(style)'><Text>First</Text>\(inside)</VStack>" }
            return switch self {
            case .link: "<NavigationLink id='link'><Text>First</Text>\(inside)</NavigationLink>"
            case .view, .viewInTab: element("navigationDestination(isPresented: attr(open), destination: :destination)")
            case .sheet: element("sheet(isPresented: attr(open), content: :destination)")
            case .popover: element("popover(isPresented: attr(open), content: :destination)")
            case .cover: element("fullScreenCover(isPresented: attr(open), content: :destination)")
            }
        }
    }

    @Test("It has the language and the direction of the page, and is disabled with what is around its element", arguments: Way.here)
    func attributes(way: Way) async throws {
        let form = "<WebForm id='form' action='/send' method='post'>\(way.opener)</WebForm>"
        let stack = "<NavigationStack>\(form)</NavigationStack>"
        let page = try await Page("""
        <vml><body lang="de" dir="rtl">\(way == .viewInTab ? "<TabView><Tab title='One'>\(stack)</Tab></TabView>" : stack)</body></vml>
        """)
        if way == .link { page.openLink() }
        #expect(await waitUntil { page.surroundings.seen != nil })
        #expect(await page.sees(.init(language: "de", direction: .rightToLeft)))

        try page.setAttribute("disabled", of: "form", to: "")
        #expect(await page.sees(.init(isEnabled: false, language: "de", direction: .rightToLeft)))
        try page.setAttribute("disabled", of: "form", to: nil)
        #expect(await page.sees(.init(language: "de", direction: .rightToLeft)))
        // SwiftUI has not built the view again, so nobody who is typing loses the keyboard.
        #expect(page.surroundings.views == 1)
        await page.close()
    }

    @Test("In a stack, it gets what SwiftUI hands there from the styles around the stack", arguments: [Way.link, .view, .viewInTab])
    func styles(way: Way) async throws {
        let expected = Surroundings()
        let window = HostedWindow(
            SwiftUI.NavigationStack(path: .constant([1])) {
                SwiftUI.Text("First").navigationDestination(for: Int.self) { _ in Surroundings.Reader(surroundings: expected) }
                    .lineSpacing(9)
            }
            .font(.caption).multilineTextAlignment(.trailing)
            .textCase(.uppercase)
            .font(.title).lineLimit(3),
            size: Page.size
        )
        #expect(await waitUntil { window.hasAppeared && expected.style != nil })
        window.close()
        var style = try #require(expected.style)

        let stack = """
        <NavigationStack style="font(.caption).multilineTextAlignment(.trailing)">
            <VStack style="lineSpacing(9)">\(way.opener)</VStack>
        </NavigationStack>
        """
        let page = try await Page("""
        <vml><body style="font(.title).lineLimit(3)">
            <WebForm action="/send" method="post" style="textCase(.uppercase)">
                \(way == .viewInTab ? "<TabView><Tab title='One'>\(stack)</Tab></TabView>" : stack)
            </WebForm>
        </body></vml>
        """)
        if way == .link { page.openLink() }
        #expect(await waitUntil { page.surroundings.style == style })

        try page.setAttribute("style", to: "foregroundStyle(.red).font(.title).lineLimit(5)")
        style.lineLimit = 5
        #expect(await waitUntil { page.surroundings.style == style })
        #expect(page.surroundings.views == 1)
        await page.close()
    }

    @Test("In a stack, it gets a modifier of the app from around the stack if the app says that this one only changes the environment", arguments: [
        Way.link, .view,
    ])
    func modifiersOfTheApp(way: Way) async throws {
        let page = try await Page("<NavigationStack style='spacious().short()'>\(way.opener)</NavigationStack>")
        if way == .link { page.openLink() }
        #expect(await waitUntil { page.surroundings.style != nil })
        #expect(page.surroundings.style?.lineSpacing == 9)
        #expect(page.surroundings.style?.lineLimit == nil)
        await page.close()
    }

    private struct Spacious: ViewModifier {
        func body(content: Content) -> some View { content.lineSpacing(9) }
    }

    private struct Short: ViewModifier {
        func body(content: Content) -> some View { content.lineLimit(1) }
    }

    // MARK: - The page

    /// What a view finds around itself.
    @MainActor
    @Observable
    final class Surroundings {
        struct Values: Equatable {
            var isEnabled = true
            var language = "en"
            var direction = LayoutDirection.leftToRight
        }

        struct Style: Equatable {
            var font: Font?
            var lineLimit: Int?
            var lineSpacing: CGFloat
            var alignment: TextAlignment
            var textCase: SwiftUI.Text.Case?
        }

        var seen: Values?
        var style: Style?
        /// How many views SwiftUI has made.
        var views = 0

        struct Reader: View {
            let surroundings: Surroundings
            @Environment(\.isEnabled) private var isEnabled
            @Environment(\.locale) private var locale
            @Environment(\.layoutDirection) private var direction
            @Environment(\.font) private var font
            @Environment(\.lineLimit) private var lineLimit
            @Environment(\.lineSpacing) private var lineSpacing
            @Environment(\.multilineTextAlignment) private var alignment
            @Environment(\.textCase) private var textCase
            @State private var isNew = true

            var body: some View {
                let values = Values(
                    isEnabled: isEnabled, language: locale.language.languageCode?.identifier ?? "", direction: direction
                )
                let style = Style(
                    font: font, lineLimit: lineLimit, lineSpacing: lineSpacing, alignment: alignment, textCase: textCase
                )
                SwiftUI.Text("Inside")
                    .onChange(of: values, initial: true) {
                        surroundings.seen = values
                        if isNew { surroundings.views += 1 }
                        isNew = false
                    }
                    .onChange(of: style, initial: true) { surroundings.style = style }
            }
        }
    }

    @MainActor
    private final class Page {
        static let size = CGSize(width: 400, height: 400)

        let surroundings = Surroundings()
        private let host = LocalVMLMockHost()
        private let engine: FyreEngine
        private let session: FyreTabSession
        private let window: HostedWindow<FyreView>

        init(_ vml: String) async throws {
            host.registerRoute("/", vml: vml)
            let registry = FyreElementRegistry.standard()
            registry.registerView("Surroundings") { [surroundings] _ in Surroundings.Reader(surroundings: surroundings) }
            registry.registerViewModifier("spacious", isInherited: true) { _ in Spacious() }
            registry.registerViewModifier("short") { _ in Short() }
            engine = FyreEngine(host: host, registry: registry)
            session = try await engine.openTab(url: URL(string: "https://app.example/"))
            let session = session
            #expect(await waitUntil { session.hasRenderedBody })
            window = HostedWindow(FyreView(session: session), size: Self.size)
            let window = window
            #expect(await waitUntil { window.hasAppeared })
        }

        func openLink() { session.openLink("link") }

        /// Without an `id`, it is the one of the `<body>`.
        func setAttribute(_ name: String, of id: String? = nil, to value: String?) throws {
            let body = try #require(session.store.root)
            let node = try #require(id.map(body.descendant(withID:)) ?? body)
            host.emitOps(tabID: session.id, ops: [
                value.map { .setAttribute(nodeID: node.id, name: name, value: $0) } ?? .removeAttribute(nodeID: node.id, name: name),
            ])
        }

        func sees(_ values: Surroundings.Values) async -> Bool { await waitUntil { self.surroundings.seen == values } }

        func close() async {
            window.close()
            await engine.shutdown()
        }
    }
}
#endif
