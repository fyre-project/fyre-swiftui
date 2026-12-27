#if os(iOS)
import FyreBridge
@testable import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Synchronization
import Testing
import UIKit
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// `swift test` checks what macOS says about these transitions, because it has none of them.
@MainActor
@Suite("Navigation transitions", .oneAtATime)
struct NavigationTransitionTests {
    /// It is at the top edge. So a page that comes out of it starts there, and any other page starts in the middle.
    private let photo = """
    <Rectangle style='frame(width: 60, height: 60).matchedTransitionSource(id: "p1", in: photos)' />
    <Spacer />
    """
    private let photosURL = URL(string: "https://fyre.local/photos")!
    private let photoURL = URL(string: "https://fyre.local/photos/p1")!

    @Test func zoomToAnotherPage() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: """
        <NavigationStack>
            <NamespaceContext id="photos"><VStack>\(photo)</VStack></NamespaceContext>
        </NavigationStack>
        """)
        let page = """
        <NavigationStack>
            <NamespaceContext id="photos">
                <Rectangle style='navigationTransition(.zoom(sourceID: "p1", in: photos))' />
            </NamespaceContext>
        </NavigationStack>
        """
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        let cards = try await growingCards(session) {
            // As a script does it. A server would need some time, and then the page comes too late for its transition.
            host.loadVML(page, into: session.id, url: photoURL, presentationHint: .push)
        } close: {
            session.goBack()
        }
        #expect(cards.allSatisfy { $0.midY < 400 }, "The page does not always come out of the photo: \(cards)")
        await engine.shutdown()
    }

    @Test func zoomInsideAPage() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nodeID: FyreNodeID = 1
        let page = try LocalVMLParser.parse("""
        <NavigationStack>
            <NamespaceContext id="photos">
                <VStack id="grid" style="navigationDestination(isPresented: attr(isOpen), destination: :detail)">
                    \(photo)
                    <Rectangle template="detail" style='navigationTransition(.zoom(sourceID: "p1", in: photos))' />
                </VStack>
            </NamespaceContext>
        </NavigationStack>
        """, startingNodeID: &nodeID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: page)])
        #expect(await waitUntil { session.store.root != nil })
        let grid = try #require(page.children.first?.children.first?.children.first)
        let cards = try await growingCards(session) {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: grid.id, name: "isOpen", value: "true")])
        } close: {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: grid.id, name: "isOpen", value: "false")])
        }
        #expect(cards.allSatisfy { $0.midY < 400 }, "The view does not always come out of the photo: \(cards)")
        await engine.shutdown()
    }

    /// The next screen is there before its page, so the link says how it opens (#317).
    @Test func zoomBeforeThePageIsThere() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: """
        <NavigationStack>
            <NamespaceContext id="photos"><VStack>
                \(photo)
                <NavigationLink destination="/photos/p1">Open
                    <Rectangle template="destination" style='navigationTransition(.zoom(sourceID: "p1", in: photos))' />
                </NavigationLink>
            </VStack></NamespaceContext>
        </NavigationStack>
        """)
        host.registerDynamicRoute(photoURL.path) { _ in .later }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        #expect(await waitUntil { session.hasRenderedBody })
        let link = try #require(link(in: session))
        let cards = try await growingCards(session) { session.activate(link.id) } close: { session.goBack() }
        #expect(cards.allSatisfy { $0.midY < 400 }, "The screen does not always come out of the photo: \(cards)")
        await engine.shutdown()
    }

    enum Way: CaseIterable { case fromServer, fromServerAndLinkSaysIt, fromScript }

    /// SwiftUI chooses the transition when a screen opens. A page that comes into it later is too late for that (#432).
    @Test("The developer hears that a page has come too late for its transition", arguments: Way.allCases)
    func lateTransition(way: Way) async throws {
        let style = #"style='navigationTransition(.zoom(sourceID: "p1", in: photos))'"#
        let page = #"<NavigationStack><NamespaceContext id="photos"><Rectangle \#(style) /></NamespaceContext></NavigationStack>"#
        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: """
        <NavigationStack>
            <NamespaceContext id="photos"><VStack>
                \(photo)
                <NavigationLink destination="/photos/p1">Open
                    \(way == .fromServerAndLinkSaysIt ? "<Rectangle template=\"destination\" \(style) />" : "")
                </NavigationLink>
            </VStack></NamespaceContext>
        </NavigationStack>
        """)
        let request = Mutex<UInt64?>(nil)
        host.registerDynamicRoute(photoURL.path) { asked in
            request.withLock { $0 = asked.id }
            return .later
        }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 402, height: 874))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        if way == .fromScript {
            host.loadVML(page, into: session.id, url: photoURL, presentationHint: .push)
        } else {
            session.activate(try #require(link(in: session)).id)
            #expect(await waitUntil { window.pagesInStack == 2 && !window.isMoving })
            #expect(session.reports.isEmpty)
            let asked = request.withLock { $0 }
            host.sendAnswer(.vml(page), to: try #require(asked))
        }
        #expect(await waitUntil { session.url == photoURL })
        _ = await settledDrawing { window.draw() }
        #expect(session.reports.count == (way == .fromServer ? 1 : 0))
        #expect(session.reports.allSatisfy { $0.hasPrefix("FYRE-MOD-002") && $0.contains("navigationTransition: The page has come too late") })
        await engine.shutdown()
    }

    /// The transition is on the stack of the sheet, and so on the whole sheet.
    @Test(arguments: [FyrePresentationHint.sheet, .fullScreenCover])
    func zoomToAStackAbove(hint: FyrePresentationHint) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: "<NavigationStack><VStack>\(photo)</VStack></NavigationStack>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 402, height: 874))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        let above = { window.window.rootViewController?.presentedViewController }
        var card: CGRect?
        // A busy machine can miss the whole animation.
        for _ in 1...8 where card == nil {
            host.loadVML(
                """
                <NavigationStack style='navigationTransition(.zoom(sourceID: "p1", in: photos))'><Rectangle /></NavigationStack>
                """,
                into: session.id,
                url: photoURL,
                presentationHint: hint
            )
            let hasOpened = await waitUntil {
                card = card ?? growingCard(in: window.window)
                return above()?.isBeingPresented == false
            }
            try #require(hasOpened)
            session.goBack()
            let hasClosed = await waitUntil { above() == nil }
            try #require(hasClosed)
        }
        #expect(try #require(card).midY < 400, "The page does not come out of the photo: \(String(describing: card))")
        await engine.shutdown()
    }

    /// SwiftUI only uses it for sheets and covers. A page that is pushed slides in as usual.
    @Test func crossFade() async throws {
        guard #available(iOS 27, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: "<Rectangle />")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 402, height: 874))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        host.loadVML(
            #"<Rectangle style="navigationTransition(.crossFade)" />"#,
            into: session.id,
            url: photoURL,
            presentationHint: .fullScreenCover
        )
        let cover = { window.window.rootViewController?.presentedViewController }
        #expect(await waitUntil { cover() != nil })
        #expect(cover()?.modalTransitionStyle == .crossDissolve)
        await engine.shutdown()
    }

    /// No stack of SwiftUI can have a page with tabs. So the client moves it, and it still looks as if SwiftUI had done that.
    @Test func tabsSlide() async throws {
        let size = CGSize(width: 402, height: 874)
        let stock = HostedWindow(TabView {
            Tab("Inbox", systemImage: "tray") {
                NavigationStack {
                    List { Text("Mail") }.navigationTitle("Inbox").toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.backward") {} }
                    }
                }
            }
        }, size: size)
        let expected = try #require(await settledDrawing { stock.hasAppeared ? stock.draw() : nil })
        stock.close()

        let host = LocalVMLMockHost()
        host.registerRoute(photosURL.path, vml: "<Rectangle />")
        host.registerRoute(photoURL.path, vml: """
        <TabView><Tab title="Inbox" systemImage="tray"><NavigationStack>
            <List style="navigationTitle('Inbox')"><Text>Mail</Text></List>
        </NavigationStack></Tab></TabView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: size)
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        /// Where the tabs are, if somebody can see them.
        func tabsX() -> CGFloat? {
            guard let tabs: UITabBarController = controller(in: window.window.rootViewController),
                  !sequence(first: tabs.view, next: \.superview).contains(where: { $0.alpha == 0 }) else { return nil }
            let layer = tabs.view.layer.presentation() ?? tabs.view.layer
            return layer.convert(layer.bounds, to: window.window.layer.presentation() ?? window.window.layer).minX
        }
        var hasSlidIn = false, hasSlidOut = false
        var tabs: Drawing?
        // A busy machine can miss the whole animation.
        for _ in 1...8 where !hasSlidIn || !hasSlidOut {
            session.navigate(to: photoURL, presentationHint: .push)
            let hasOpened = await waitUntil {
                let x = tabsX()
                hasSlidIn = hasSlidIn || x.map((1..<401).contains) == true
                return x == 0
            }
            try #require(hasOpened)
            if !hasSlidIn || !hasSlidOut { tabs = await settledDrawing { window.draw() } }
            session.goBack()
            let hasClosed = await waitUntil {
                let x = tabsX()
                hasSlidOut = hasSlidOut || x.map((1..<401).contains) == true
                return x == nil
            }
            try #require(hasClosed)
        }
        #expect(hasSlidIn)
        #expect(hasSlidOut)
        #expect(tabs?.looksLike(expected) == true)
        await engine.shutdown()
    }

    /// Shows a page, opens the photo and closes it again, several times in a row without a break. Returns where the photo
    /// was each time while it was still growing.
    private func growingCards(_ session: FyreTabSession, open: () -> Void, close: () -> Void) async throws -> [CGRect] {
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 402, height: 874))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        let stack: UINavigationController = try #require(controller(in: window.window.rootViewController))
        let grid = try #require(stack.topViewController)
        var cards: [CGRect] = []
        // A busy machine can miss the whole animation.
        for round in 1...8 where round <= 3 || cards.isEmpty {
            var card: CGRect?
            open()
            let hasOpened = await waitUntil {
                card = card ?? growingCard(in: window.window)
                return stack.viewControllers.count == 2 && grid.view.window == nil
            }
            try #require(hasOpened)
            card.map { cards.append($0) }
            let photo = try #require(stack.topViewController)
            close()
            let hasClosed = await waitUntil {
                stack.viewControllers.count == 1 && photo.view.window == nil && !session.showsNextPage
            }
            try #require(hasClosed)
        }
        #expect(session.reports.isEmpty)
        try #require(!cards.isEmpty)
        return cards
    }

    private func link(in session: FyreTabSession) -> FyreNode? {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.last, node.tagName != "NavigationLink" { nodes = nodes.dropLast() + node.children }
        return nodes.last
    }

    /// The frame of a view that is larger than the photo and does not fill the window yet.
    private func growingCard(in window: UIWindow) -> CGRect? {
        var views: [UIView] = [window]
        while let view = views.popLast() {
            views += view.subviews
            let layer = view.layer.presentation() ?? view.layer
            let frame = layer.convert(layer.bounds, to: window.layer.presentation() ?? window.layer)
            if (100..<320).contains(frame.width), frame.height > 100, abs(frame.midX - window.bounds.midX) < 2 {
                return frame
            }
        }
        return nil
    }

    private func controller<Controller: UIViewController>(in parent: UIViewController?) -> Controller? {
        guard let parent else { return nil }
        return parent as? Controller ?? parent.children.lazy.compactMap { controller(in: $0) }.first
    }
}
#endif
