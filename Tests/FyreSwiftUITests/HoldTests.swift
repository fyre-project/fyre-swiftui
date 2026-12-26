#if os(iOS)
import SwiftUI
import Testing
import UIKit
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The controllers of UIKit around a page that can ask before the user leaves it. `LeavingUITests` leaves pages with a finger.
@MainActor
@Suite("Holding a page", .oneAtATime)
struct HoldTests {
    @Test("Where nobody can ask, the back button and the swipe are those of the system", arguments: [false, true])
    func nativeStack(isListening: Bool) async throws {
        let page = try await HeldPage(isListening: isListening, isTouched: false)
        let stack = try #require(page.stack)
        #expect(stack.topViewController?.navigationItem.backAction == nil)
        #expect(stack.interactivePopGestureRecognizer?.isEnabled == true)
        #expect(stack.view.gestureRecognizers?.contains { $0.delegate is PageHolder.HolderView } != true)
        stack.popViewController(animated: false)
        #expect(await waitUntil { page.session.pageURL == HeldPage.start && page.session.navigation.path.isEmpty })
        #expect(page.session.activeDialog == nil)
        await page.close()
    }

    @Test("The back button asks, and until then the page stays as it is")
    func backButton() async throws {
        let page = try await HeldPage()
        let (field, controller) = (try #require(page.field), try #require(page.stack?.topViewController))
        #expect(await waitUntil { controller.navigationItem.backAction != nil })
        for isLeaving in [false, true] {
            controller.navigationItem.backAction.map { UIButton().sendAction($0) }
            #expect(await waitUntil { page.question != nil })
            #expect(page.stack?.topViewController === controller && page.session.navigation.path.count == 1)
            page.session.respondToDialog(isLeaving ? .accepted(text: nil) : .dismissed)
            #expect(await waitUntil { page.window.hosting.presentedViewController == nil })
            if isLeaving { break }
            // The keyboard comes back a moment after the alert has gone.
            #expect(await waitUntil { page.look == .filledIn }, "\(page.look)")
            #expect(page.field === field)
        }
        #expect(await waitUntil { page.session.pageURL == HeldPage.start && page.stack?.viewControllers.count == 1 })
        await page.close()
    }

    @Test("When the page does not ask any more, the system goes back again")
    func noLongerHeld() async throws {
        let page = try await HeldPage()
        let controller = try #require(page.stack?.topViewController)
        #expect(await waitUntil { controller.navigationItem.backAction != nil })
        page.host.runScript("removeEventListener", ["beforeunload"], in: page.session.id)
        #expect(await waitUntil { controller.navigationItem.backAction == nil })
        #expect(page.stack?.view.gestureRecognizers?.contains { $0.delegate is PageHolder.HolderView } != true)
        await page.close()
    }

    @Test("A page that asks too late comes back with its text, its cursor and its scroll position")
    func tooLate() async throws {
        let page = try await HeldPage(isListening: false)
        // The client has not heard of this when the user goes back.
        page.host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: page.session.id)
        page.session.setStackItems([], in: .client(from: 0))
        #expect(page.session.navigation.path.isEmpty)
        #expect(await waitUntil { page.question != nil })
        #expect(page.session.navigation.path.count == 1)
        page.session.respondToDialog(.dismissed)
        #expect(await waitUntil { page.window.hosting.presentedViewController == nil && page.look == .filledIn }, "\(page.look)")
        await page.close()
    }

    @Test("A sheet stays open and asks, unless the page keeps it open itself")
    func sheet() async throws {
        let page = try await HeldPage(hint: .sheet)
        let sheet = try #require(page.window.hosting.presentedViewController)
        let controller = try #require(sheet.presentationController)
        #expect(await waitUntil { controller.delegate?.presentationControllerShouldDismiss?(controller) == false })
        for isLeaving in [false, true] {
            controller.delegate?.presentationControllerDidAttemptToDismiss?(controller)
            #expect(await waitUntil { sheet.presentedViewController is UIAlertController })
            page.session.respondToDialog(isLeaving ? .accepted(text: nil) : .dismissed)
            #expect(await waitUntil { sheet.presentedViewController == nil })
            #expect(isLeaving || page.window.hosting.presentedViewController === sheet)
        }
        #expect(await waitUntil { page.window.hosting.presentedViewController == nil && page.session.pageURL == HeldPage.start })
        await page.close()
    }

    @Test("On a sheet of the app with a stack in it, a later page also keeps the sheet open, but only while it is there")
    func sheetOfApp() async throws {
        let page = try await HeldPage(isInSheetOfApp: true)
        let controller = try #require(page.window.hosting.presentedViewController?.presentationController)
        func isHeld() -> Bool { controller.delegate?.presentationControllerShouldDismiss?(controller) == false }
        func answer(_ response: FyreDialogResponse) async {
            #expect(await waitUntil { page.question != nil })
            page.session.respondToDialog(response)
            #expect(await waitUntil { page.question == nil })
        }
        #expect(await waitUntil { isHeld() })
        controller.delegate?.presentationControllerDidAttemptToDismiss?(controller)
        await answer(.dismissed)
        #expect(page.session.pageURL == HeldPage.form && page.window.hosting.presentedViewController != nil)

        page.session.setStackItems([], in: .app)
        await answer(.accepted(text: nil))
        #expect(await waitUntil { page.session.pageURL == HeldPage.start && !isHeld() })

        try await page.openForm()
        #expect(await waitUntil { isHeld() })
        controller.delegate?.presentationControllerDidAttemptToDismiss?(controller)
        await answer(.accepted(text: nil))
        #expect(await waitUntil { page.window.hosting.presentedViewController == nil })
        #expect(page.engine.session(for: page.session.id) == nil)
        await page.close()
    }

    /// What opens right after the user has left a page.
    enum Next: CaseIterable { case newPage, samePage, severalPages }

    /// SwiftUI alone would take the new page for the one that the user leaves.
    @Test("What opens while the question closes stays there, with the right pages below it", arguments: Next.allCases, [false, true])
    func nextPage(next: Next, isInSheetOfApp: Bool) async throws {
        let page = try await HeldPage(isInSheetOfApp: isInSheetOfApp)
        for _ in 1...(next == .newPage ? 4 : 2) {
            page.session.setStackItems([], in: isInSheetOfApp ? .app : .client(from: 0))
            #expect(await waitUntil { page.question != nil })
            page.session.respondToDialog(.accepted(text: nil))
            #expect(await waitUntil { page.session.pageURL == HeldPage.start })
            if next == .severalPages { page.session.navigate(to: HeldPage.list, presentationHint: .push) }
            try await page.openForm(isNew: next != .samePage)
            #expect(page.stack?.viewControllers.count == (next == .severalPages ? 3 : 2))
        }
        await page.close()
    }

    @Test("Where nobody can ask, a sheet closes as always")
    func nativeSheet() async throws {
        let page = try await HeldPage(isTouched: false, hint: .sheet)
        let controller = try #require(page.window.hosting.presentedViewController?.presentationController)
        #expect(controller.delegate?.presentationControllerShouldDismiss?(controller) != false)
        await page.close()
    }
}

/// A page with a form in front of another one. The engine is the one of the tests.
@MainActor
private final class HeldPage {
    static let start = URL(string: "https://app.example/")!
    static let list = URL(string: "https://app.example/list")!
    static let form = URL(string: "https://app.example/form")!
    /// The field stays in sight when the user scrolls a bit. Otherwise the system itself scrolls to it when the keyboard comes back,
    /// in any app.
    private static let content = """
    <ScrollView><VStack>\(rows(1...6))<TextField id="field" prompt="Name" />\(rows(7...80))</VStack></ScrollView>
    """
    private static func rows(_ numbers: ClosedRange<Int>) -> String { numbers.map { "<Text>Row \($0)</Text>" }.joined() }

    /// An app that shows the tab in a stack on a sheet.
    private struct SheetOfApp: View {
        let session: FyreTabSession
        @State private var isOpen = true

        var body: some View {
            SwiftUI.Text("My App").sheet(isPresented: $isOpen) {
                SwiftUI.NavigationStack { FyreView(session: session) }
            }
        }
    }

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<AnyView>

    init(
        isListening: Bool = true, isTouched: Bool = true, hint: FyrePresentationHint? = nil, isInSheetOfApp: Bool = false
    ) async throws {
        host.registerRoute("/", vml: "<NavigationStack><Text>Start</Text></NavigationStack>")
        host.registerRoute("/list", vml: "<Text>List</Text>")
        host.registerRoute("/form", vml: Self.content)
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.start)
        window = HostedWindow(
            isInSheetOfApp ? AnyView(SheetOfApp(session: session)) : AnyView(FyreView(session: session)),
            size: sceneOfApp.screen.bounds.size
        )
        #expect(await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared })
        try await openForm(isListening: isListening, isTouched: isTouched, hint: hint)
    }

    /// Without `isNew`, the user goes forward to the form that they have left, and it is as it was.
    func openForm(
        isListening: Bool = true, isTouched: Bool = true, hint: FyrePresentationHint? = nil, isNew: Bool = true
    ) async throws {
        if !isNew {
            session.goForward()
        } else if let hint {
            host.loadVML(Self.content, into: session.id, url: Self.form, presentationHint: hint)
        } else {
            session.navigate(to: Self.form, presentationHint: .push)
        }
        #expect(await waitUntil { self.session.navigation.activeURL == Self.form && self.isAtRest && self.hasField(isNew: isNew) })
        guard isNew else {
            #expect(await waitUntil { self.session.navigation.entryThatCanAsk != nil && self.field?.text == "Ada" })
            return
        }
        if isListening { host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: session.id) }
        guard isTouched else { return }
        await fillIn()
        #expect(await waitUntil { self.look == .filledIn && self.knowsWhatUserHasDone }, "\(self.look), \(String(describing: self.knownField?.controlState))")
    }

    func close() async {
        window.hosting.dismiss(animated: false)
        window.close()
        await engine.shutdown()
    }

    // MARK: UIKit

    private var controllers: [UIViewController] {
        var found: [UIViewController] = []
        var controllers = [window.window.rootViewController].compactMap(\.self)
        while let controller = controllers.popLast() {
            found.append(controller)
            controllers += controller.children + [controller.presentedViewController].compactMap(\.self)
        }
        return found
    }

    var stack: UINavigationController? { controllers.lazy.compactMap { $0 as? UINavigationController }.first }
    var question: UIAlertController? {
        controllers.lazy.compactMap { $0 as? UIAlertController }.first { $0.title == "Leave this page?" && !$0.isBeingPresented }
    }
    private var isAtRest: Bool {
        stack?.transitionCoordinator == nil && !controllers.contains { $0.isBeingPresented || $0.isBeingDismissed }
    }

    private func view<Found: UIView>(_ type: Found.Type) -> Found? {
        var views: [UIView] = [window.window]
        while let view = views.popLast() {
            if let view = view as? Found, view.window != nil, !view.isHidden { return view }
            views += view.subviews
        }
        return nil
    }

    // MARK: The Page

    var field: UITextField? { view(UITextField.self) }
    /// The one that the user has filled in last. Until its page has gone, it is still there.
    private weak var lastField: UITextField?

    private func hasField(isNew: Bool) -> Bool { field.map { !isNew || $0 !== lastField } == true }

    /// The user types, puts the cursor behind the first letter, and scrolls. The client only believes a cursor in the control that has the
    /// focus, and it hears of that a moment later.
    private func fillIn() async {
        guard let field else { return }
        lastField = field
        field.becomeFirstResponder()
        #expect(await waitUntil { self.knownField != nil })
        field.insertText("Ada")
        #expect(await waitUntil { self.knownField?.typedText == "Ada" })
        let place = field.position(from: field.beginningOfDocument, offset: 1)
        field.selectedTextRange = place.flatMap { field.textRange(from: $0, to: $0) }
        guard let scrollView = field.scrollView else { return }
        scrollView.contentOffset.y = 60 - scrollView.adjustedContentInset.top
    }

    /// The field that has the focus, as the client knows it.
    private var knownField: FyreNode? { session.pendingFocusNodeID.flatMap(session.store.node(for:)) }

    /// The client hears of the cursor and the scroll position a moment later.
    private var knowsWhatUserHasDone: Bool {
        knownField?.selectedPositions == 1..<1 && !FyreRestorableSessionState.scrolledContainers(in: session).isEmpty
    }

    struct Look: Equatable {
        /// How the user has left the form.
        static let filledIn = Look(text: "Ada", hasFocus: true, cursor: 1, scrolled: 60)

        var text: String?
        var hasFocus = false
        var cursor: Int?
        var scrolled: Int?
    }

    /// What the user sees in the form now.
    var look: Look {
        window.layout()
        guard let field else { return Look() }
        return Look(
            text: field.text,
            hasFocus: field.isFirstResponder,
            cursor: field.selectedTextRange.map { field.offset(from: field.beginningOfDocument, to: $0.start) },
            scrolled: field.scrollView.map { Int(($0.contentOffset.y + $0.adjustedContentInset.top).rounded()) }
        )
    }
}

private extension UIView {
    var scrollView: UIScrollView? { sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first }
}
#endif
