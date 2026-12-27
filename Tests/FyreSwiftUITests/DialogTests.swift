#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Shows `alert`, `confirm` and `prompt` of a script above whatever a page has open.
@MainActor
@Suite("Dialogs of scripts", .oneAtATime)
struct DialogTests {
    @Test("A dialog appears in what is open", arguments: Layer.withContent)
    func appearsInOpenContent(layer: Layer) async throws {
        let page = try await Page([layer])
        await page.open(0)

        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog?.sheetParent === page.topWindow })
        #expect(page.topWindow !== page.window.window)
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])

        // It does not take the content with it.
        #expect(await waitUntil { page.dialog == nil })
        #expect(page.topWindow !== page.window.window)
        await page.close()
    }

    @Test("From the second dialog of a page on, the user can block all others, until another page opens")
    func blocksFurtherDialogs() async throws {
        let page = try await Page([])
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog != nil })
        #expect(!page.hasButton("Block Dialogs"))
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        #expect(await waitUntil { page.dialog == nil })

        page.ask(.confirm(message: "Sure?"), id: 2)
        page.ask(.alert(message: "Still there?"), id: 3)
        #expect(await waitUntil { page.dialog != nil && page.hasButton("Block Dialogs") })
        #expect(page.key(of: "OK") == "\r")
        page.press("Block Dialogs")
        page.ask(.prompt(message: "Name?", defaultText: "Ada"), id: 4)
        let blocked = await page.answers(4).sorted { $0.requestID < $1.requestID }.dropFirst()
        #expect(Array(blocked) == (2...4).map { .init(requestID: $0, response: .dismissed) })
        #expect(await waitUntil { page.dialog == nil })

        // The questions of the client always come.
        page.ask(.leavePage, id: 5)
        #expect(await waitUntil { page.hasButton("Stay") })
        page.press("Stay")
        #expect(await page.answers(5).last == .init(requestID: 5, response: .dismissed))
        #expect(await waitUntil { !page.hasButton("Stay") })

        await page.showAnotherPage()
        page.ask(.confirm(message: "Sure?"), id: 6)
        #expect(await waitUntil { page.dialog != nil })
        #expect(!page.hasButton("Block Dialogs"))
        page.press("OK")
        #expect(await page.answers(6).last == .init(requestID: 6, response: .accepted(text: nil)))
        #expect(await waitUntil { page.dialog == nil })

        // Also next to "Block Dialogs", Return is for OK, not only in a confirm.
        page.ask(.alert(message: "Still there?"), id: 7)
        #expect(await waitUntil { page.hasButton("Block Dialogs") })
        #expect(page.key(of: "OK") == "\r")
        page.press("OK")
        #expect(await page.answers(7).last == .init(requestID: 7, response: .accepted(text: nil)))
        await page.close()
    }

    @Test("A dialog appears above an inspector")
    func appearsAboveInspector() async throws {
        let page = try await Page([.inspector])
        page.set(open: true, 0)

        for id in 1...2 as ClosedRange<UInt64> {
            page.ask(.confirm(message: "Sure?"), id: id)
            #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })
            page.press("Cancel")
            #expect(await page.answers(Int(id)).last == .init(requestID: id, response: .dismissed))
            #expect(await waitUntil { page.dialog == nil })
            page.set(open: false, 0)
        }
        await page.close()
    }

    @Test("A dialog appears in the topmost of two", arguments: Layer.withContent, Layer.withContent)
    func appearsInTopmost(outer: Layer, inner: Layer) async throws {
        let page = try await Page([outer, inner])
        await page.open(0)
        let outerWindow = page.topWindow
        await page.open(1)

        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog?.sheetParent === page.topWindow })
        #expect(page.topWindow !== outerWindow)

        // The topmost one closes, and the dialog moves to the one below without an answer.
        page.set(open: false, 1)
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === outerWindow })
        page.set(open: false, 0)
        #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })
        #expect(page.host.recordedDialogResponses.isEmpty)

        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        await page.close()
    }

    @Test("A dialog that is open moves to what opens after it", arguments: Layer.withContent)
    func movesUp(layer: Layer) async throws {
        let page = try await Page([layer])
        page.ask(.prompt(message: "Name?", defaultText: "Ada"))
        #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })

        await page.open(0)
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === page.topWindow })
        #expect(page.host.recordedDialogResponses.isEmpty)
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: "Ada"))])
        await page.close()
    }

    @Test("A page can open something and ask at once", arguments: Layer.withContent)
    func asksWhileOpening(layer: Layer) async throws {
        let page = try await Page([layer])
        page.set(open: true, 0)
        page.ask(.alert(message: "Hello"))
        #expect(await waitUntil { page.topWindow !== page.window.window })
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === page.topWindow })
        #expect(page.host.recordedDialogResponses.isEmpty)

        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        await page.close()
    }

    @Test("A dialog appears in a sheet that a link has opened, and in what its page opens", arguments: Layer.withContent)
    func appearsInNavigationSheet(layer: Layer) async throws {
        // Without a stack of its own, the page would also be drawn behind the sheet (#48).
        let page = try await Page([layer], rootTag: "NavigationStack")
        try await page.navigate(to: "sheet", presentationHint: .sheet)
        #expect(await waitUntil { page.window.window.attachedSheet != nil })
        let sheet = page.topWindow

        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === sheet })
        page.press("OK")
        #expect(await page.answers(1).count == 1)
        #expect(await waitUntil { page.dialog == nil })

        await page.open(0, above: sheet)
        page.ask(.confirm(message: "Sure?"), id: 2)
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === page.topWindow })
        #expect(page.topWindow !== sheet)
        page.press("OK")
        #expect(await page.answers(2).count == 2)
        await page.close()
    }

    @Test("A script that hears that the user has closed something can ask", arguments: Layer.withContent)
    func asksAfterClosing(layer: Layer) async throws {
        let page = try await Page([layer])
        await page.open(0)
        page.closeTop()
        #expect(await waitUntil { page.hasHeardDismiss })

        // The page waits for the answer, so it cannot take back the attribute yet.
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        #expect(await waitUntil { page.dialog == nil })
        #expect(page.topWindow === page.window.window)
        #expect(page.popovers.isEmpty)

        page.set(open: false, 0)
        await page.open(0)
        page.ask(.confirm(message: "Sure?"), id: 2)
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === page.topWindow })
        #expect(page.topWindow !== page.window.window)
        await page.close()
    }

    @Test("A popover that the page closes stays closed when a script asks something at once")
    func asksWhilePopoverCloses() async throws {
        let page = try await Page([.popover])
        await page.open(0)
        page.set(open: false, 0)
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })
        #expect(page.popovers.isEmpty)
        page.press("OK")
        #expect(await waitUntil { page.dialog == nil })
        await page.close()
    }

    @Test("A dialog moves down when the page removes what has opened a layer", arguments: Layer.withContent)
    func movesDownAfterRemoval(layer: Layer) async throws {
        let page = try await Page([layer, .sheet])
        await page.open(0)
        let outerWindow = page.topWindow
        await page.open(1)
        page.set(open: false, 1)
        #expect(await waitUntil { page.topWindow === outerWindow })
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === outerWindow })

        page.remove(0)
        #expect(await waitUntil { page.dialog?.sheetParent === page.window.window })
        #expect(page.host.recordedDialogResponses.isEmpty)
        await page.close()
    }

    /// The system shows no second alert above an alert.
    @Test("A dialog waits until an alert of a style closes", arguments: [Layer.alert, .confirmationDialog])
    func waitsForAlert(layer: Layer) async throws {
        let page = try await Page([layer])
        page.set(open: true, 0)
        #expect(await waitUntil { page.hasButton("Of the page") })
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.session.activeDialog != nil })

        // The page waits for the answer, so it cannot take back the attribute yet.
        page.press("Of the page")
        #expect(await waitUntil { page.dialog != nil })
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        page.set(open: false, 0)

        // The page closes the alert itself.
        #expect(await waitUntil { page.dialog == nil })
        page.set(open: true, 0)
        #expect(await waitUntil { page.hasButton("Of the page") })
        page.ask(.confirm(message: "Sure?"), id: 2)
        page.set(open: false, 0)
        #expect(await waitUntil { page.dialog != nil })
        page.press("Cancel")
        #expect(await page.answers(2).last == .init(requestID: 2, response: .dismissed))
        await page.close()
    }

    @Test("A script that a button of an alert has started can ask", arguments: [Layer.alert, .confirmationDialog])
    func asksAfterAlert(layer: Layer) async throws {
        let page = try await Page([layer])
        page.set(open: true, 0)
        #expect(await waitUntil { page.hasButton("Of the page") })
        page.press("Of the page")
        #expect(await waitUntil { !page.hasButton("Of the page") })

        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog != nil })
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])
        await page.close()
    }

    @Test("An alert in the page below holds nothing back that appears in a sheet")
    func ignoresAlertBelow() async throws {
        let page = try await Page([.alert, .sheet], isNested: false)
        await page.open(1)
        page.set(open: true, 0)
        page.ask(.confirm(message: "Sure?"))
        #expect(await waitUntil { page.dialog != nil && page.dialog?.sheetParent === page.window.window.attachedSheet })
        page.press("OK")
        #expect(await page.answers(1) == [.init(requestID: 1, response: .accepted(text: nil))])

        // Otherwise the alert still opens after the window has closed, and brings the window back.
        page.set(open: false, 0)
        page.set(open: false, 1)
        #expect(await waitUntil { page.window.window.sheets.isEmpty })
        await page.close()
    }

    @Test("The dialogs of a page go away with it")
    func closesWithItsPage() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Home</Text>")
        host.registerRoute("/next", vml: "<Text>Next</Text>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        for id in 1...2 as ClosedRange<UInt64> {
            host.emitDialog(FyreDialogRequest(id: id, tabID: session.id, kind: .alert(message: "Hello")))
        }
        #expect(await waitUntil { window.window.attachedSheet != nil && session.pendingDialogCount == 1 })

        session.navigate(to: URL(string: "https://app.example/next")!)
        #expect(await waitUntil { window.window.attachedSheet == nil && session.activeDialog == nil })
        #expect(session.pendingDialogCount == 0)
        window.close()
        await engine.shutdown()
    }

    @Test("A dialog that nobody waits for any more gets no answer, and the next one shows")
    func cancelledDialog() async throws {
        let host = WaitingHost(neededAnswers: 1)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        for id in 1...4 as ClosedRange<UInt64> {
            host.delegate?.hostDidRequestDialog(FyreDialogRequest(id: id, tabID: session.id, kind: .alert(message: "Hello")))
        }
        #expect(await waitUntil { session.activeDialog?.id == 1 && session.pendingDialogCount == 3 })
        for id in [3, 1] as [UInt64] {
            host.delegate?.hostDidCancelRequest(FyreCancelledRequest(tabID: session.id, kind: .dialog, id: id))
        }
        #expect(await waitUntil { session.activeDialog?.id == 2 && session.pendingDialogCount == 1 })
        session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { session.activeDialog?.id == 4 })
        #expect(await waitUntil { host.answers == [2: .accepted(text: nil)] })
        await engine.shutdown()
    }

    @Test("The answer overtakes the tap whose script waits for it")
    func answersAtOnce() async throws {
        let host = WaitingHost(neededAnswers: 1)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.delegate?.hostDidRequestDialog(FyreDialogRequest(id: 1, tabID: session.id, kind: .confirm(message: "Sure?")))
        #expect(await waitUntil { session.activeDialog != nil })

        session.dispatchCustomEvent(2, name: "ask", detailJSON: "{}")
        #expect(await waitUntil { host.isWaiting })
        session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { host.answers == [1: .accepted(text: nil)] && !host.isWaiting })
    }

    /// Until the engine has the answer, it ignores what leads out of the page (client-spec 9.5). The page would then close without a question.
    @Test("What the user does right after an answer reaches the engine after it")
    func stepAfterAnswer() async throws {
        let host = WaitingHost(neededAnswers: 1, turnsOfAnswer: 1_000)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.delegate?.hostDidRequestDialog(FyreDialogRequest(id: 1, tabID: session.id, kind: .leavePage))
        #expect(await waitUntil { session.activeDialog != nil })
        session.respondToDialog(.dismissed)
        session.goBack()
        #expect(await waitUntil { host.answersBeforeStep != nil })
        #expect(host.answersBeforeStep == [1: .dismissed])
        await engine.shutdown()
    }

    @Test("Closing a tab answers the dialogs that a tap waits for, before the tab goes")
    func answersWhenClosing() async throws {
        let host = WaitingHost(neededAnswers: 2)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        for id in 1...2 as ClosedRange<UInt64> {
            host.delegate?.hostDidRequestDialog(FyreDialogRequest(id: id, tabID: session.id, kind: .alert(message: "Hello")))
        }
        #expect(await waitUntil { session.pendingDialogCount == 1 })

        session.dispatchCustomEvent(2, name: "ask", detailJSON: "{}")
        #expect(await waitUntil { host.isWaiting })
        let closing = Task { await engine.closeTab(session) }
        #expect(await waitUntil { host.answersBeforeClosing == [1: .dismissed, 2: .dismissed] })
        closing.cancel()
    }

    // MARK: Guests on the page

    private nonisolated static let parcels = "https://parcels.example:8443"

    /// What a guest has asked, and what it has heard. Waiting for that with `await` would never end if the answer does not come.
    @MainActor
    private final class Question {
        private(set) var answer: FyreDialogResponse?
        private(set) var task: Task<Void, Never>?

        init(_ kind: FyreDialogKind, of guest: FyreGuestDialogs, from origin: String = parcels, on page: FyreRenderContext) {
            task = Task { answer = await guest.ask(kind, from: origin, on: page) }
        }

        func hears(_ expected: FyreDialogResponse, sourceLocation: SourceLocation = #_sourceLocation) async {
            #expect(await waitUntil { self.answer == expected }, "\(String(describing: answer))", sourceLocation: sourceLocation)
        }
    }

    @Test("A question of a guest always says who asks, and those of the page look as before")
    func guestHasName() async throws {
        let page = try await Page([]), guest = FyreGuestDialogs()
        for (kind, title) in [(.alert(message: "Hello"), "Alert"), (.confirm(message: "Hello"), "Confirm")] as [(FyreDialogKind, String)] {
            page.ask(kind)
            #expect(await waitUntil { page.dialog != nil })
            #expect(page.textsOfDialog.contains(title) && page.textsOfDialog.contains("Hello"), "\(page.textsOfDialog)")
            page.press("OK")
            #expect(await waitUntil { page.dialog == nil })

            let question = Question(kind, of: guest, on: page.context())
            #expect(await waitUntil { page.dialog != nil })
            #expect(page.textsOfDialog.contains("parcels.example") && page.textsOfDialog.contains("Hello"), "\(page.textsOfDialog)")
            #expect(!page.textsOfDialog.contains(title))
            page.press("OK")
            await question.hears(.accepted(text: nil))
            #expect(await waitUntil { page.dialog == nil })
        }
        // The engine has not asked, so it hears nothing of that.
        #expect(await page.answers(2).count == 2)
        await page.close()
    }

    @Test("A guest gets what the user has written, or hears that the user has cancelled")
    func guestPrompt() async throws {
        let page = try await Page([]), guest = FyreGuestDialogs()
        for (button, expected) in [("OK", .accepted(text: "Ada")), ("Cancel", .dismissed)] as [(String, FyreDialogResponse)] {
            let question = Question(.prompt(message: "Name?", defaultText: "Ada"), of: guest, on: page.context())
            #expect(await waitUntil { page.dialog != nil })
            page.press(button)
            await question.hears(expected)
            #expect(await waitUntil { page.dialog == nil })
        }
        await page.close()
    }

    @Test("The user can block the dialogs of one guest, and those of the page and of the others still come")
    func blocksGuest() async throws {
        let page = try await Page([]), guest = FyreGuestDialogs(), other = FyreGuestDialogs()
        let first = Question(.alert(message: "1"), of: guest, on: page.context())
        #expect(await waitUntil { page.dialog != nil })
        #expect(!page.hasButton("Block Dialogs"))
        page.press("OK")
        await first.hears(.accepted(text: nil))
        #expect(await waitUntil { page.dialog == nil })

        let more = [2, 3].map { Question(.confirm(message: "\($0)"), of: guest, on: page.context()) }
        #expect(await waitUntil { page.hasButton("Block Dialogs") && page.session.pendingDialogCount == 1 })
        page.press("Block Dialogs")
        for question in more { await question.hears(.dismissed) }
        await Question(.alert(message: "4"), of: guest, on: page.context()).hears(.dismissed)
        #expect(await waitUntil { page.dialog == nil })

        page.ask(.alert(message: "Of the page"))
        #expect(await waitUntil { page.textsOfDialog.contains("Of the page") })
        #expect(!page.hasButton("Block Dialogs"))
        page.press("OK")
        #expect(await waitUntil { page.dialog == nil })
        let last = Question(.alert(message: "Of the other one"), of: other, from: "https://weather.example", on: page.context())
        #expect(await waitUntil { page.textsOfDialog.contains("weather.example") })
        #expect(!page.hasButton("Block Dialogs"))
        page.press("OK")
        await last.hears(.accepted(text: nil))
        await page.close()
    }

    @Test("Blocking the dialogs of the page does not block those of a guest")
    func blocksPageOnly() async throws {
        let page = try await Page([])
        page.session.blocksScriptDialogs = true
        let question = Question(.alert(message: "Hello"), of: FyreGuestDialogs(), on: page.context())
        #expect(await waitUntil { page.dialog != nil })
        page.press("OK")
        await question.hears(.accepted(text: nil))
        await page.close()
    }

    @Test("What a guest asks waits behind all questions of the page, also behind those that come later")
    func guestComesLast() async throws {
        let page = try await Page([])
        page.ask(.alert(message: "1"), id: 1)
        #expect(await waitUntil { page.dialog != nil })
        let question = Question(.alert(message: "Of the guest"), of: FyreGuestDialogs(), on: page.context())
        #expect(await waitUntil { page.session.pendingDialogCount == 1 })
        for id in 2...3 as ClosedRange<UInt64> { page.ask(.alert(message: "\(id)"), id: id) }
        #expect(await waitUntil { page.session.pendingDialogCount == 3 })
        for message in ["1", "2", "3", "Of the guest"] {
            #expect(await waitUntil { page.textsOfDialog.contains(message) }, "\(message): \(page.textsOfDialog)")
            page.press("OK")
        }
        await question.hears(.accepted(text: nil))
        #expect(await page.answers(3).map(\.requestID) == [1, 2, 3])
        await page.close()
    }

    @Test("Without a name of who asks, or in the words of the app, nothing appears, and the author reads why", arguments: [
        (.confirm(message: "Sure?"), ""), (.confirm(message: "Sure?"), "null"), (.alert(message: "Hello"), "parcels.example"),
        (.prompt(message: "Password?", defaultText: ""), "data:text/plain,Hello"), (.alert(message: "Hello"), "https://"),
        (.leavePage, parcels), (.sendAgain, parcels),
    ] as [(FyreDialogKind, String)])
    func guestWithoutName(kind: FyreDialogKind, origin: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let page = try await Page([.sheet])
        let element = try #require(page.session.store.node(for: 10))
        await Question(kind, of: FyreGuestDialogs(), from: origin, on: page.context(of: element)).hears(.dismissed)
        #expect(page.session.activeDialog == nil && page.session.pendingDialogCount == 0)
        #expect(await waitUntil { !events.isEmpty })
        #expect(events.map(\.code) == ["FYRE-VIEW-002"])
        #expect(events.first?.message.contains("nobody would have known who asks") == true, "\(events)")
        #expect(events.first?.nodeSummary?.hasPrefix("<VStack") == true)
        await page.close()
    }

    /// Everything after which nobody can answer a guest any more.
    enum Ending: CaseIterable { case anotherPage, elementGone, windowClosed, tabClosed, taskCancelled, closed }

    @Test("The dialogs of a guest go away by themselves, and no script of it waits for ever", arguments: Ending.allCases)
    func guestIsGone(ending: Ending) async throws {
        let page = try await Page([.sheet]), guest = FyreGuestDialogs()
        let element = try #require(page.session.store.node(for: 10)), context = page.context(of: element)
        let questions = (1...2).map { Question(.confirm(message: "\($0)"), of: guest, on: context) }
        #expect(await waitUntil { page.dialog != nil && page.session.pendingDialogCount == 1 })
        switch ending {
        case .anotherPage: await page.showAnotherPage()
        case .elementGone: page.remove(0)
        case .windowClosed: page.window.close()
        case .tabClosed: await page.closeTab()
        case .taskCancelled: questions.forEach { $0.task?.cancel() }
        case .closed: guest.close()
        }
        for question in questions { await question.hears(.dismissed) }
        #expect(await waitUntil { page.dialog == nil && page.session.activeDialog == nil && page.session.pendingDialogCount == 0 })
        #expect(page.host.recordedDialogResponses.isEmpty)

        // Whoever asks now, asks nobody. Only what the guest itself has ended can go on.
        let canGoOn = [.taskCancelled, .closed].contains(ending)
        let last = Question(.alert(message: "Again"), of: guest, on: context)
        if canGoOn {
            #expect(await waitUntil { page.dialog != nil })
            page.press("OK")
        }
        await last.hears(canGoOn ? .accepted(text: nil) : .dismissed)
        await page.close()
    }

    @Test("Nobody answers a guest on a page that another one covers")
    func guestOnCoveredPage() async throws {
        let page = try await Page([])
        await Question(.alert(message: "Hello"), of: FyreGuestDialogs(), on: page.context().withFrozenSnapshot(true)).hears(.dismissed)
        #expect(page.session.activeDialog == nil)
        await page.close()
    }
}

/// What a style can open.
enum Layer: String, CaseIterable {
    case sheet, popover, inspector, alert, confirmationDialog

    /// Those with a window of their own that other things can open in.
    static let withContent: [Layer] = [.sheet, .popover]

    var style: String {
        switch self {
        case .alert, .confirmationDialog:
            "\(rawValue)(\"Page\", isPresented: attr(open), actions: :content)"
        default:
            "\(rawValue)(isPresented: attr(open), content: :content)"
        }
    }
}

/// A page in a window. Each layer opens from the one before it, or all of them open from the page. The test plays the engine.
@MainActor
private final class Page {
    let host = ProgrammaticMockHost()
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let engine: FyreEngine
    private let root: FyreSubtreeNode

    init(_ layers: [Layer], isNested: Bool = true, rootTag: String = "VStack") async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()

        var content: [FyreSubtreeNode] = []
        for (index, layer) in layers.enumerated().reversed() {
            let id = Self.layerID(index)
            let isAlert = layer == .alert || layer == .confirmationDialog
            let label = FyreSubtreeNode(id: id + 3, kind: .element, tagName: "Text", children: [
                FyreSubtreeNode(id: id + 4, kind: .text, textValue: isAlert ? "Of the page" : "Layer")
            ])
            let opened = FyreSubtreeNode(
                id: id + 1,
                kind: .element,
                tagName: isAlert ? "Button" : "VStack",
                attributes: ["template": "content", "style": isAlert ? "" : "padding(80)"],
                children: [label] + (isNested ? content : [])
            )
            let anchor = FyreSubtreeNode(id: id + 2, kind: .element, tagName: "Divider")
            let element = FyreSubtreeNode(
                id: id,
                kind: .element,
                tagName: "VStack",
                attributes: ["style": layer.style],
                children: [anchor, opened]
            )
            content = isNested ? [element] : [element] + content
        }
        root = FyreSubtreeNode(id: 1, kind: .document, children: [
            FyreSubtreeNode(id: 2, kind: .element, tagName: rootTag, children: content)
        ])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        let session = session
        #expect(await waitUntil { session.store.root != nil })
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 500, height: 400))
        let window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    private static func layerID(_ index: Int) -> FyreNodeID { FyreNodeID(10 * (index + 1)) }

    // MARK: What the page does

    func set(open: Bool, _ index: Int) {
        host.emitOps(tabID: session.id, ops: [
            .setAttribute(nodeID: Self.layerID(index), name: "open", value: "\(open)")
        ])
    }

    /// Removes the element that has opened a layer.
    func remove(_ index: Int) {
        host.emitOps(tabID: session.id, ops: [.removeNode(nodeID: Self.layerID(index))])
    }

    /// Opens a layer that has a window of its own, and waits for that window.
    func open(_ index: Int, above lower: NSWindow? = nil) async {
        let lower = lower ?? topWindow
        set(open: true, index)
        let isOpen = await waitUntil { self.topWindow !== lower }
        #expect(isOpen)
    }

    func ask(_ kind: FyreDialogKind, id: UInt64 = 1) {
        host.emitDialog(FyreDialogRequest(id: id, tabID: session.id, kind: kind))
    }

    /// What the view of a guest finds in its environment. `element` is the one that it is in.
    func context(of element: FyreNode? = nil) -> FyreRenderContext { FyreRenderContext(session: session, node: element) }

    func closeTab() async { await engine.closeTab(session) }

    /// Shows the same page again at another address.
    func navigate(to path: String, presentationHint: FyrePresentationHint) async throws {
        for (index, path, hint) in [(0, "", nil), (1, path, presentationHint)] {
            let url = try #require(URL(string: "https://fyre.local/\(path)"))
            host.emitNavigation(FyreNavigationEvent(
                tabID: session.id,
                kind: .committed,
                url: url,
                entryIndex: index,
                entryKey: "entry-\(index)",
                presentationHint: hint
            ))
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        }
    }

    /// Shows a page with other elements, as after a link.
    func showAnotherPage() async {
        let other = FyreSubtreeNode(id: 100, kind: .document, children: [
            FyreSubtreeNode(id: 101, kind: .element, tagName: "VStack")
        ])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: other)])
        #expect(await waitUntil { self.session.store.root?.id == 100 })
    }

    var hasHeardDismiss: Bool {
        host.recordedInputs.contains {
            if case .customEvent(_, name: "dismiss", _, _) = $0.event { true } else { false }
        }
    }

    /// The first `count` answers.
    func answers(_ count: Int) async -> [ProgrammaticMockHost.RecordedDialogResponse] {
        #expect(await waitUntil { self.host.recordedDialogResponses.count >= count })
        return host.recordedDialogResponses
    }

    // MARK: What is on the screen

    /// The window that shows the script's dialog.
    var dialog: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.sheetParent != nil && button("OK", in: $0) != nil }
    }

    /// The title and the message of the script's dialog.
    var textsOfDialog: [String] {
        var texts: [String] = [], views = [dialog?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let field = view as? NSTextField, !field.isHidden { texts.append(field.stringValue) }
            views += view.subviews
        }
        return texts
    }

    /// The topmost sheet or popover, without alerts, or else the window of the page.
    var topWindow: NSWindow {
        var top = window.window
        while let next = NSApp.windows.first(where: { candidate in
            guard candidate.isVisible else { return false }
            return Self.isPopover(candidate) ? candidate.parent === top : candidate.sheetParent === top && !(candidate is NSPanel)
        }) {
            top = next
        }
        return top
    }

    /// Also those that no longer belong to a window.
    var popovers: [NSWindow] {
        NSApp.windows.filter { $0.isVisible && Self.isPopover($0) }
    }

    private static func isPopover(_ window: NSWindow) -> Bool {
        window.className.contains("Popover")
    }

    /// Closes the topmost sheet or popover as the user does.
    func closeTop() {
        topWindow.cancelOperation(nil)
    }

    func hasButton(_ title: String) -> Bool {
        NSApp.windows.contains { $0.isVisible && button(title, in: $0) != nil }
    }

    func press(_ title: String) {
        let button = shownButton(title)
        #expect(button != nil)
        button?.performClick(nil)
    }

    /// The key that presses a button.
    func key(of title: String) -> String? { shownButton(title)?.keyEquivalent }

    private func shownButton(_ title: String) -> NSButton? {
        NSApp.windows.lazy.filter(\.isVisible).compactMap { self.button(title, in: $0) }.first
    }

    private func button(_ title: String, in window: NSWindow) -> NSButton? {
        var views = [window.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let button = view as? NSButton, button.title == title { return button }
            views += view.subviews
        }
        return nil
    }
}

/// An engine that returns from `dispatchInput` only when it has the answers that the script waits for.
private final class WaitingHost: FyreEngineHost {
    private struct State {
        var answers: [UInt64: FyreDialogResponse] = [:]
        var answersBeforeClosing: [UInt64: FyreDialogResponse]?
        var answersBeforeStep: [UInt64: FyreDialogResponse]?
        var waiting: CheckedContinuation<Void, Never>?
    }

    private let neededAnswers: Int
    /// How long an answer is on its way, so that something else can overtake it.
    private let turnsOfAnswer: Int
    private let state = Mutex(State())

    /// Only the engine and the test use it, on the main actor.
    nonisolated(unsafe) weak var delegate: (any FyreHostDelegate)?

    var answers: [UInt64: FyreDialogResponse] { state.withLock { $0.answers } }
    var answersBeforeClosing: [UInt64: FyreDialogResponse]? { state.withLock { $0.answersBeforeClosing } }
    var answersBeforeStep: [UInt64: FyreDialogResponse]? { state.withLock { $0.answersBeforeStep } }
    var isWaiting: Bool { state.withLock { $0.waiting != nil } }

    init(neededAnswers: Int, turnsOfAnswer: Int = 0) {
        self.neededAnswers = neededAnswers
        self.turnsOfAnswer = turnsOfAnswer
    }

    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {
        await withCheckedContinuation { continuation in
            state.withLock { $0.waiting = continuation }
        }
    }

    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async {
        for _ in 0..<turnsOfAnswer { await Task.yield() }
        let waiting = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.answers[requestID] = response
            guard state.answers.count == neededAnswers else { return nil }
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume()
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        state.withLock { $0.answersBeforeClosing = $0.answers }
    }

    static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? { LocalVMLMockHost.address(address, relativeTo: page) }
    func parse(_ vml: String, manifest: FyreDialectManifest) -> FyreSubtreeNode { FyreSubtreeNode(id: 1, kind: .document) }
    func start() async throws {}
    func shutdown() async {}
    func setSites(_ sites: [String]) async {}
    func createTab(
        initialURL: URL?, profile: FyreClientProfile?, isScriptClosable: Bool, geometry: GeometrySnapshot
    ) async throws -> FyreTabID { 1 }
    func navigate(tabID: FyreTabID, url: URL, presentationHint: FyrePresentationHint?) async {}
    func reload(tabID: FyreTabID) async {}
    func retry(tabID: FyreTabID, isFromUser: Bool) async {}
    func stop(tabID: FyreTabID) async {}
    func goHistory(tabID: FyreTabID, delta: Int) async {
        state.withLock { $0.answersBeforeStep = $0.answers }
    }

    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {}
    func forgetEntry(tabID: FyreTabID, entryKey: String) async {}
    func requestResync(tabID: FyreTabID) async {}
    func notifyLayoutUpdated(tabID: FyreTabID) async {}
    func setVisibility(tabID: FyreTabID, visible: Bool) async {}
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async {}
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async {}
    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {}
    func setNetworkReachability(_ reachability: FyreReachabilityState) async {}
    func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async {}
    func registerDialectManifest(_ manifest: FyreDialectManifest) async {}
    func respondToCall(id: UInt64, response: FyreCallResponse) async {}
    func respondToFile(id: UInt64, destination: URL?) async {}
    func retryFile(id: UInt64) async {}
    func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {}
    func cancelResource(id: UInt64) {}
    func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] { urls.map { _ in false } }
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async {}
    func flushStorage() async {}
    func registerCapability(_ provider: any FyreCapabilityProvider) async {}
    func unregisterCapability(id: String) async {}
}
#endif
