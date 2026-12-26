#if !os(watchOS)
import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The next page comes in place of the last one (client-spec 9.1). Nobody sees more than that: nothing slides, fades or flashes.
@MainActor
@Suite("A page in place of another one", .oneAtATime)
struct PageInPlaceTests {
    enum Content: String, CaseIterable {
        case plain = "<VStack>_</VStack>"
        case scrollView = "<ScrollView><VStack>_</VStack></ScrollView>"
        case list = "<List>_</List>"
        case form = "<Form>_</Form>"
        case stack = #"<NavigationStack><List style='navigationTitle("§")'>_</List></NavigationStack>"#
        case tabs = """
        <TabView><Tab title="Tab" systemImage="house" value="a">
            <NavigationStack><List style='navigationTitle("§")'>_</List></NavigationStack>
        </Tab></TabView>
        """

        /// The bar gets wider and changes its color with an animation, but only if the page itself changes it.
        func page(_ name: String, barWidth: Int) -> String {
            let bar = """
            <Color name="\(barWidth < 100 ? "red" : "blue")" width="\(barWidth)" \
            style="frame(width: attr(width), height: 20).animation(.linear(duration: 2), value: attr(width))" />
            """
            let rows = (0..<30).map { "<Text>\(name) \($0)</Text>" }.joined()
            return rawValue.replacing("_", with: "\(bar)\(rows)").replacing("§", with: name)
        }
    }

    enum Place: CaseIterable { case firstPage, pushedPage }

    private static func url(_ name: String) -> URL { URL(string: "https://fyre.local/\(name)")! }

    /// What both pages have. Between the last ones, another native stack is in front.
    nonisolated static let contents = Content.allCases.map { [$0, $0] } + [[.tabs, .plain], [.plain, .tabs], [.stack, .plain], [.list, .stack]]

    /// Shows one of the two pages at this place, where no other one was before.
    private func open(
        _ name: String, _ contents: [Content], at place: Place
    ) async throws -> (HostedWindow<FyreView>, FyreTabSession, Drawing) {
        let host = LocalVMLMockHost()
        host.registerRoute("/start", vml: "<NavigationStack><Text>Start</Text></NavigationStack>")
        host.registerRoute("/one", vml: contents[0].page("One", barWidth: 40))
        host.registerRoute("/two", vml: contents[1].page("Two", barWidth: 200))
        let session = try await FyreEngine(host: host).openTab(url: Self.url(place == .firstPage ? name : "start"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 600))
        #if os(tvOS)
        // Otherwise a button or the tab gets the focus, and grows.
        window.window.isUserInteractionEnabled = false
        #endif
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        if place == .pushedPage {
            _ = await settledDrawing { shown(in: window) }
            session.navigate(to: Self.url(name), presentationHint: .push)
            #expect(await waitUntil { session.url == Self.url(name) })
        }
        return (window, session, try #require(await settledDrawing(patience: .seconds(1)) { shown(in: window) }))
    }

    private func shown(in window: HostedWindow<FyreView>) -> Drawing? {
        #if os(macOS)
        // A bar that comes makes the window larger.
        window.window.setContentSize(CGSize(width: 400, height: 600))
        #endif
        return window.draw()
    }

    @Test("It is there in one step, and looks as if nothing had been there before", arguments: contents, Place.allCases)
    func oneStep(contents: [Content], place: Place) async throws {
        let (other, otherSession, expected) = try await open("two", contents, at: place)
        other.close()
        await otherSession.engine.shutdown()
        let (window, session, before) = try await open("one", contents, at: place)
        #expect(!before.looksLike(expected))

        var last: Drawing?
        var others: [Drawing] = []
        func draw() -> Drawing? {
            guard let drawing = shown(in: window), drawing != last else { return last }
            last = drawing
            // An animation could have hundreds of them, and an iPad does not have enough memory for that.
            if others.count < 5, !drawing.looksLike(before), !drawing.looksLike(expected) { others.append(drawing) }
            return drawing
        }
        session.navigate(to: Self.url("two"))
        #expect(await waitUntil { _ = draw(); return session.url == Self.url("two") })
        _ = await settledDrawing(expected: expected, draw: draw)
        #expect(last?.looksLike(expected) == true, "\(last?.difference(from: expected) ?? -1)")
        #if os(macOS)
        // SwiftUI shows and hides the bar of the window with the tabs one moment after the page.
        if place == .firstPage, contents == [.plain, .tabs] || contents == [.tabs, .plain] { others = Array(others.dropFirst()) }
        #endif
        for (index, other) in others.enumerated() {
            Issue.record("A picture shows neither page")
            let name = contents.map { "\($0)" }.joined(separator: "-")
            if let png = other.png { Attachment.record(png, named: "\(name)-\(place)-\(index).png") }
        }
        window.close()
        await session.engine.shutdown()
    }

    @Test("After a tap on a link in a sidebar, an iPhone shows the next column, as in SwiftUI. It only has room for one")
    func nextColumn() async throws {
        let size = CGSize(width: 900, height: 600)
        let host = LocalVMLMockHost()
        for name in ["start", "one"] {
            host.registerRoute("/\(name)", vml: """
            <NavigationSplitView>
                <List template="sidebar" style='navigationTitle("Inbox")'><NavigationLink destination="/one">Ada</NavigationLink></List>
                <NavigationStack template="detail"><Text style='navigationTitle("Letter")'>This is \(name)</Text></NavigationStack>
            </NavigationSplitView>
            """)
        }
        func columns(_ name: String, _ column: NavigationSplitViewColumn) -> some View {
            NavigationSplitView(columnVisibility: .constant(.automatic), preferredCompactColumn: .constant(column)) {
                List { Button("Ada") {} }.navigationTitle("Inbox")
            } detail: {
                NavigationStack { Text("This is \(name)").navigationTitle("Letter") }
            }
        }
        let session = try await FyreEngine(host: host).openTab(url: Self.url("start"))
        #expect(await waitUntil { session.hasRenderedBody })
        await expectMatch(FyreView(session: session), size: size, patience: .seconds(1)) { columns("start", .sidebar) }
        let window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { window.hasAppeared })
        let link = try #require(session.store.root?.first("NavigationLink"))
        session.activate(link.id)
        #expect(await waitUntil { session.url == Self.url("one") })
        window.close()
        await expectMatch(FyreView(session: session), size: size, patience: .seconds(1)) { columns("one", .detail) }
        await session.engine.shutdown()
    }
}

private extension FyreNode {
    func first(_ tagName: String) -> FyreNode? { self.tagName == tagName ? self : children.lazy.compactMap { $0.first(tagName) }.first }
}
#endif
