#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// After a push, the next screen is there before its page, as in SwiftUI (#317).
@MainActor
@Suite("While a page loads", .oneAtATime)
struct NextScreenTests {
    private static let url = URL(string: "https://fyre.local/report")!
    nonisolated static let hints = [FyrePresentationHint.push, .sheet, .fullScreenCover]

    private func start(_ hint: FyrePresentationHint?, key: String? = nil, from link: FyreNodeID? = nil, in tab: TestTab) {
        tab.host.emitNavigationStart(
            FyreNavigationStart(tabID: tab.session.id, url: Self.url, entryKey: key, presentationHint: hint, sourceNodeID: link)
        )
    }

    private func abort(_ reason: FyreNavigationAbortReason, in tab: TestTab) {
        tab.host.emitNavigationAbort(tabID: tab.session.id, reason: reason)
    }

    /// The native page in front of the first one, or the sheet, if SwiftUI shows it.
    private func screen(in tab: TestTab) -> NavigationCoordinator.StackEntry? {
        let session = tab.session, stacks = session.shownPage(at: session.navigation.topPlace).innerStacks().map { FyreStackID.element($0.viewID) }
        let items = (stacks + [.client(from: 0), .client(from: 1)]).flatMap(session.stackItems(in:))
        let pages = items.compactMap { if case .page(let entry) = $0 { entry } else { nil } }
        return (pages + session.shownModals).last { session.hasViews(of: $0.id) }
    }

    private func texts(in tab: TestTab) -> [String] {
        (tab.window.accessibilityElements + tab.window.sheetAccessibilityElements).flatMap(\.all).flatMap { [$0.value, $0.label] }.compactMap(\.self)
    }

    private func isOnScreen(_ text: String, in tab: TestTab) async -> Bool { await waitUntil { texts(in: tab).contains(text) } }

    @Test("The next screen is there at once, and the page comes into it", arguments: hints)
    func screenBeforePage(hint: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        #expect(!tab.session.isLoading)
        start(hint, in: tab)
        #expect(await waitUntil { screen(in: tab) != nil })
        #expect(tab.session.isLoading && tab.session.canGoBack && tab.session.url?.lastPathComponent == "home")
        await tab.settle()
        let screen = try #require(screen(in: tab)), sheet = tab.window.window.sheets.first
        #expect((sheet != nil) == (hint != .push))

        try tab.show(.stack("<Text>Report</Text>"), key: "report", index: 1, hint: hint)
        #expect(await isOnScreen("Report", in: tab))
        #expect(self.screen(in: tab) == screen && tab.window.window.sheets.first === sheet)
        #expect(!tab.session.isLoading && tab.session.navigation.nextScreen == nil && tab.shows("report"))
        // From here on, it is a page like any other, also when it loads again.
        start(hint, key: "report", in: tab)
        #expect(await waitUntil { tab.session.isLoading })
        #expect(tab.session.navigation.nextScreen == nil)
        try tab.show(.stack("<Text>Newer</Text>"), key: "report", index: 1, hint: hint)
        #expect(await isOnScreen("Newer", in: tab))
        #expect(self.screen(in: tab) == screen && tab.window.window.sheets.first === sheet)
        tab.session.goBack()
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [.goBack] })
        await tab.close()
    }

    @Test("A page that is there right away slides in as always")
    func fastPage() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        let changes = tab.session.changesInPlace
        start(.push, in: tab)
        try tab.show(.stack("<Text>Report</Text>"), key: "report", index: 1)
        #expect(await isOnScreen("Report", in: tab))
        #expect(tab.session.navigation.path.map(\.id) == ["report"] && tab.session.changesInPlace == changes)
        await tab.close()
    }

    @Test("Going back from a screen without a page stops it, and is no step in the history", arguments: hints)
    func goesBack(hint: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        start(hint, in: tab)
        #expect(await waitUntil { screen(in: tab) != nil })
        await tab.settle()
        if hint == .push { try await tab.window.pressBack() } else { tab.window.window.sheets.first?.cancelOperation(nil) }
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [.stop] })
        #expect(await waitUntil { screen(in: tab) == nil && tab.window.window.sheets.isEmpty })

        // The answer was on its way already. It does not come as a screen of its own, and the engine follows the user.
        try tab.show(.stack("<Text>Report</Text>"), key: "report", index: 1, hint: hint)
        let back = ProgrammaticMockHost.NavigationAction.returnToEntry(key: "home", url: URL(string: "https://fyre.local/home")!, left: ["report"])
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [.stop, back] })
        #expect(tab.session.navigation.path.isEmpty && tab.session.shownModals.isEmpty)
        try tab.show(.stack("<Text>Home</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && screen(in: tab) == nil })
        await tab.close()
    }

    @Test("If the page cannot load, the screen says why, and the user can try again there", arguments: zip(hints, [false, true, false]))
    func failure(hint: FyrePresentationHint, isOffline: Bool) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        start(hint, in: tab)
        #expect(await waitUntil { screen(in: tab) != nil })
        await tab.settle()
        let screen = try #require(screen(in: tab))
        func fail() {
            let failure = FyreNavigationFailure(url: Self.url, message: "No answer", statusCode: nil, isOffline: isOffline)
            tab.host.emitNavigationFailure(tabID: tab.session.id, failure: failure)
            abort(.failure, in: tab)
        }
        fail()
        #expect(await isOnScreen("No answer", in: tab))
        #expect(!tab.session.isLoading && texts(in: tab).count { $0 == "No answer" } == 1)
        let retry = (tab.window.accessibilityElements + tab.window.sheetAccessibilityElements).flatMap(\.all).first { $0.label == "Retry" }
        _ = try #require(retry).press()
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [.retry(isFromUser: true)] })
        start(hint, in: tab)
        #expect(await waitUntil { !texts(in: tab).contains("No answer") })
        #expect(tab.session.lastNavigationFailure == nil && self.screen(in: tab) == screen)

        // The user gives up.
        fail()
        #expect(await isOnScreen("No answer", in: tab))
        tab.session.goBack()
        #expect(await waitUntil { self.screen(in: tab) == nil && tab.window.window.sheets.isEmpty })
        #expect(tab.session.lastNavigationFailure == nil && tab.host.recordedNavigations.count == 1)
        await tab.settle()
        #expect(!texts(in: tab).contains("No answer"))
        await tab.close()
    }

    @Test("Without a page, the screen goes away", arguments: zip(
        [FyreNavigationAbortReason.stopped, .noPage, .file, .otherWebsite, .superseded],
        [FyrePresentationHint.push, .sheet, .push, .fullScreenCover, .push]
    ))
    func nothingToShow(reason: FyreNavigationAbortReason, hint: FyrePresentationHint) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        start(hint, in: tab)
        #expect(await waitUntil { screen(in: tab) != nil })
        await tab.settle()
        abort(reason, in: tab)
        #expect(await waitUntil { screen(in: tab) == nil && tab.window.window.sheets.isEmpty })
        #expect(!tab.session.isLoading && tab.host.recordedNavigations.isEmpty && tab.isTopOfStack("home"))
        await tab.close()
    }

    @Test("After a second tap on the link, it is still the same screen")
    func secondTap() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        start(.push, in: tab)
        #expect(await waitUntil { screen(in: tab) != nil })
        let screen = try #require(screen(in: tab))
        abort(.superseded, in: tab)
        start(.push, in: tab)
        await tab.settle()
        // Nothing says that the screen stays, so this only gives it time to go.
        // swiftlint:disable:next fixed_wait
        try await Task.sleep(for: .milliseconds(100))
        #expect(tab.session.navigation.nextScreen?.entry == screen && tab.session.isLoading)
        await tab.close()
    }

    @Test("A page in place shows nothing until it is there")
    func inPlace() async throws {
        let tab = try await TestTab(.stack("<TextField />"))
        start(nil, in: tab)
        #expect(await waitUntil { tab.session.isLoading })
        await tab.settle()
        #expect(screen(in: tab) == nil)
        let field = try #require(tab.window.all(NSTextField.self).first { $0.isEditable })
        tab.window.window.makeFirstResponder(field)
        tab.window.press("a")
        #expect(await waitUntil { tab.texts == ["a"] })
        tab.session.stopLoading()
        #expect(await waitUntil { tab.host.recordedNavigations.map(\.action) == [.stop] })
        abort(.stopped, in: tab)
        #expect(await waitUntil { !tab.session.isLoading })
        await tab.close()
    }

    // MARK: - What the Screen Shows

    @Test("The screen shows what the link has for it, or else the screen of the site", arguments: [false, true])
    func content(hasDestination: Bool) async throws {
        let destination = "<Text template='destination' style='navigationTitle(\"The Year\")'>Almost there</Text>"
        let tab = try await TestTab(.stack("""
        <NavigationLink destination="/report"><Text>Report</Text>\(hasDestination ? destination : "")</NavigationLink>
        """))
        let screens = try tab.parse("<Text>One moment</Text>")
        tab.engine.lifecycleTemplates.keepTemplates(of: FyreDocument(
            url: Self.url, lifecycleTemplates: [.init(kind: .connecting, presentation: .automatic, root: screens)], root: screens
        ))
        let link = try #require(tab.node { $0.tagName == "NavigationLink" })
        tab.session.activate(link.id)
        start(.push, from: link.id, in: tab)
        #expect(await isOnScreen(hasDestination ? "Almost there" : "One moment", in: tab))
        #expect(!texts(in: tab).contains(hasDestination ? "One moment" : "Almost there"))
        if hasDestination { #expect(await waitUntil { tab.window.window.title == "The Year" }) }
        // Nothing of it reaches the page.
        #expect(tab.taps == [link.id])
        await tab.close()
    }

    @Test("The screen comes in the stack with the link, and moves if the page has no such stack", arguments: ["left", "right"], [false, true])
    func inStack(side: String, hasStacks: Bool) async throws {
        func page(_ name: String) -> TestTab.Markup {
            func column(_ id: String) -> String {
                "<NavigationStack id='\(id)'><NavigationLink id='\(id)-link' destination='/report'>\(name)</NavigationLink></NavigationStack>"
            }
            return .plain("<HStack>\(column("left"))\(column("right"))</HStack>")
        }
        let tab = try await TestTab(page("Home"))
        let stack = try #require(tab.node { $0.explicitID == side }), link = try #require(tab.node { $0.explicitID == "\(side)-link" })
        func items() -> [FyreStackItem] { tab.session.stackItems(in: .element(stack.viewID)) }
        start(.push, from: link.id, in: tab)
        #expect(await waitUntil { items().count == 1 && screen(in: tab) != nil })
        await tab.settle()

        // The user has tapped the wrong one.
        let otherLink = try #require(tab.node { $0.tagName == "NavigationLink" && $0 !== link })
        abort(.superseded, in: tab)
        start(.push, from: otherLink.id, in: tab)
        #expect(await waitUntil { items().isEmpty })
        abort(.superseded, in: tab)
        start(.push, from: link.id, in: tab)
        #expect(await waitUntil { items().count == 1 && screen(in: tab) != nil })
        await tab.settle()
        let screen = items()

        try tab.show(hasStacks ? page("Report") : .plain("<Text>Report</Text>"), key: "report", index: 1, source: link.id)
        #expect(await waitUntil { tab.shows("report") })
        #expect(hasStacks ? items() == screen : items().isEmpty && tab.session.navigation.path.map(\.entryKey) == ["report"])
        await tab.close()
    }

    @Test("Switching between side-by-side stacks in the same turn never adds a second back button (#504)", arguments: ["left", "right"])
    func switchStacksInSameTurn(first: String) async throws {
        func column(_ id: String) -> String {
            "<NavigationStack id='\(id)'><NavigationLink id='\(id)-link' destination='/report'>Home</NavigationLink></NavigationStack>"
        }
        let tab = try await TestTab(.plain("<HStack>\(column("left"))\(column("right"))</HStack>"))
        let firstStack = try #require(tab.node { $0.explicitID == first })
        let firstLink = try #require(tab.node { $0.explicitID == "\(first)-link" })
        let other = first == "left" ? "right" : "left"
        let otherStack = try #require(tab.node { $0.explicitID == other })
        let otherLink = try #require(tab.node { $0.explicitID == "\(other)-link" })

        func begin(from link: FyreNode) {
            tab.session.receiveNavigationStart(
                FyreNavigationStart(tabID: tab.session.id, url: Self.url, entryKey: nil, presentationHint: .push, sourceNodeID: link.id)
            )
        }

        // Push into the first stack, lay out immediately (leaving its ShownPath waiting), then switch to the other stack before the turn ends.
        begin(from: firstLink)
        tab.window.layout()
        tab.session.receiveNavigationAbort(.superseded)
        begin(from: otherLink)
        tab.window.layout()
        #expect(await waitUntil {
            tab.session.stackItems(in: .element(firstStack.viewID)).isEmpty
                && tab.session.stackItems(in: .element(otherStack.viewID)).count == 1
                && screen(in: tab) != nil
        })
        await tab.settle()

        // Switch back and forth in rapid succession with layouts in between, then move out to a plain page.
        tab.session.receiveNavigationAbort(.superseded)
        begin(from: firstLink)
        tab.window.layout()
        tab.session.receiveNavigationAbort(.superseded)
        begin(from: otherLink)
        tab.window.layout()
        #expect(await waitUntil {
            tab.session.stackItems(in: .element(otherStack.viewID)).count == 1 && screen(in: tab) != nil
        })
        await tab.settle()

        try tab.show(.plain("<Text>Report</Text>"), key: "report", index: 1, source: otherLink.id)
        tab.window.layout()
        #expect(await waitUntil { tab.shows("report") })
        #expect(tab.session.navigation.path.map(\.entryKey) == ["report"])
        await tab.close()
    }
}
#endif
