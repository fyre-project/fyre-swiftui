#if os(iOS)
import FyreBridge
import FyreSwiftUI
import SwiftUI
import Testing
import UIKit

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
        host.registerRoute(photoURL.path, vml: """
        <NavigationStack>
            <NamespaceContext id="photos">
                <Rectangle style='navigationTransition(.zoom(sourceID: "p1", in: photos))' />
            </NamespaceContext>
        </NavigationStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: photosURL)
        let cards = try await growingCards(session) {
            session.navigate(to: photoURL)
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

    /// Shows a page, opens the photo and closes it again, several times in a row without a break. Returns where the photo
    /// was each time while it was still growing.
    private func growingCards(_ session: FyreTabSession, open: () -> Void, close: () -> Void) async throws -> [CGRect] {
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 402, height: 874))
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        let stack = try #require(navigationController(in: window.window.rootViewController))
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
                stack.viewControllers.count == 1 && photo.view.window == nil && !session.hasMountedDestination
            }
            try #require(hasClosed)
        }
        #expect(session.debugDiagnostics.map(\.message).isEmpty)
        try #require(!cards.isEmpty)
        return cards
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

    private func navigationController(in controller: UIViewController?) -> UINavigationController? {
        guard let controller else { return nil }
        return controller as? UINavigationController
            ?? controller.children.lazy.compactMap(navigationController).first
    }
}
#endif
