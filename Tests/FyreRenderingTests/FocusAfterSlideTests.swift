#if os(tvOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
import UIKit
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A page with a stack of its own takes the place of the client's stack. UIKit locks the focus of a stack while a page slides in there, and if the
/// stack goes away in the middle, nothing has the focus until the user presses a button.
@MainActor
@Suite("The focus after a slide", .oneAtATime)
struct FocusAfterSlideTests {
    private nonisolated static let tabs = """
    <TabView><Tab title="Home"><NavigationStack><Button>Play</Button></NavigationStack></Tab><Tab title="Settings"><Text>Settings</Text></Tab></TabView>
    """

    /// A page that leads on by itself, for example because the user is signed in already.
    @Test("The next page has the focus, also if it comes while the last one still slides in", arguments: [
        tabs, "<Text>Offline</Text><NavigationStack><Button>Play</Button></NavigationStack>",
    ], [nil, FyrePresentationHint.push])
    func pageDuringASlide(page: String, hint: FyrePresentationHint?) async throws {
        let address = try #require(URL(string: "https://fyre.local/"))
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Button>Sign in</Button>")
        host.registerRoute("/login", vml: "<VStack><Text>One moment</Text><Button>Cancel</Button></VStack>")
        host.registerRoute("/start", vml: page)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: address)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 1920, height: 1080))
        var lastPage: String? { session.navigation.path.last?.url.lastPathComponent }
        /// What has left the window can have the focus for a moment longer.
        func hasFocus() -> Bool { UIFocusSystem.focusSystem(for: window.window)?.focusedItem.map { window.window.contains($0) } == true }
        #expect(await waitUntil { hasFocus() })
        // In a stack that has only just appeared, SwiftUI opens a page without a slide.
        _ = await waitUntilStill(hasFocus)

        session.navigate(to: address.appending(path: "login"), presentationHint: .push)
        #expect(await waitUntil { window.isMoving })
        session.navigate(to: address.appending(path: "start"), presentationHint: hint)
        var isDuringSlide = false
        #expect(await waitUntil {
            if lastPage != "start" { isDuringSlide = window.isMoving }
            return lastPage == "start"
        })
        #expect(isDuringSlide, "The page has come too late for this test")
        #expect(await waitUntil { !window.isMoving && hasFocus() })
        #expect(await waitUntilStill(hasFocus) == true)

        // The page before has it, too, when the user goes back.
        session.goBack()
        #expect(await waitUntil { lastPage != "start" && !window.isMoving && hasFocus() })
        window.close()
        await engine.shutdown()
    }
}
#endif
