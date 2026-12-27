#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A page can ask before the user leaves it. The engine decides about that, and the client asks. `FyreTCKTests.leavingPages`
/// has every way out of a page.
@MainActor
@Suite("Leaving a page", .oneAtATime)
struct LeavingTests {
    private nonisolated static let words = [
        ("en", "Leave this page?", "Leave", "Stay"), ("de", "Seite verlassen?", "Verlassen", "Bleiben"),
    ]

    @Test("The user is asked in their own language, and until then the page stays as it is", arguments: words)
    func backButton(language: String, question: String, leave: String, stay: String) async throws {
        let tab = try await AskingTab(language: language)
        let (field, scrollView) = (try #require(tab.field), try #require(tab.scrollView))

        try await tab.window.pressBack()
        try #require(await waitUntil { tab.hasButton(leave) })
        #expect(tab.textsOfDialog.contains(question), "\(tab.textsOfDialog)")
        tab.pressInDialog(stay)
        #expect(await waitUntil { tab.dialog == nil })
        #expect(await waitUntil { tab.look == .filledIn }, "\(tab.look)")
        #expect(tab.field === field && tab.scrollView === scrollView)

        // The next time, the page asks again.
        try await tab.window.pressBack()
        #expect(await waitUntil { tab.hasButton(leave) })
        #expect(tab.session.navigation.path.count == 1 && tab.field === field)
        tab.pressInDialog(leave)
        #expect(await waitUntil { tab.session.pageURL == AskingTab.start && tab.session.navigation.path.isEmpty })
        #expect(await waitUntil { tab.field == nil && tab.window.backItem == nil })
        await tab.close()
    }

    @Test("Without something to lose, the user goes back at once", arguments: [nil, "preventDefault"])
    func nothingToLose(listener: String?) async throws {
        let tab = try await AskingTab(listener: listener, isTouched: listener == nil)
        // The engine has had no time to say anything.
        tab.session.setStackItems([], in: .client(from: 0))
        #expect(tab.session.navigation.path.isEmpty)
        #expect(await waitUntil { tab.session.pageURL == AskingTab.start })
        #expect(tab.session.activeDialog == nil)
        await tab.close()
    }

    @Test("The user is not held by an engine that says nothing")
    func silentEngine() async throws {
        let tab = try await AskingTab(listener: "hang")
        let clock = Clock()
        tab.session.sleep = clock.pass
        try await tab.window.pressBack()
        try #require(await waitUntil { clock.waits.contains(.seconds(2)) })
        #expect(tab.session.navigation.path.count == 1)
        clock.end()
        #expect(await waitUntil { tab.session.navigation.path.isEmpty && tab.window.backItem == nil })
        #expect(tab.session.pageURL == AskingTab.form)

        // The engine has only waited for the script. Now it follows.
        tab.host.advanceClock(by: .seconds(1))
        #expect(await waitUntil { tab.session.pageURL == AskingTab.start })
        #expect(tab.session.navigation.path.isEmpty && !tab.session.page(for: tab.session.navigation.topEntry).isFrozen)
        await tab.close()
    }

    @Test("Two quick taps on the back button go back once")
    func twoTaps() async throws {
        let tab = try await AskingTab(pagesBefore: ["/list"])
        tab.session.setStackItems(Array(tab.items.dropLast()), in: .client(from: 0))
        tab.session.setStackItems(Array(tab.items.dropLast()), in: .client(from: 0))
        try #require(await waitUntil { tab.hasButton("Leave") })
        tab.pressInDialog("Leave")
        #expect(await waitUntil { tab.session.pageURL?.path() == "/list" && tab.session.navigation.path.count == 1 })
        // A second step would come before this page.
        tab.session.navigate(to: AskingTab.form, presentationHint: .push)
        #expect(await waitUntil { tab.session.pageURL == AskingTab.form })
        #expect(tab.session.navigation.path.map(\.url.path) == ["/list", "/form"])
        await tab.close()
    }

    @Test("A sheet or a cover stays open until the user has answered, and the question is on it", arguments: [
        FyrePresentationHint.sheet, .fullScreenCover,
    ])
    func sheet(hint: FyrePresentationHint) async throws {
        let tab = try await AskingTab(hint: hint)
        let sheet = try #require(tab.window.window.sheets.first)
        func close() { tab.session.navigation.modals.removeLast() }
        close()
        try #require(await waitUntil { tab.hasButton("Stay") && tab.dialog?.sheetParent === sheet })
        tab.pressInDialog("Stay")
        #expect(await waitUntil { tab.dialog == nil })
        #expect(tab.window.window.sheets == [sheet])

        close()
        #expect(await waitUntil { tab.hasButton("Leave") })
        tab.pressInDialog("Leave")
        #expect(await waitUntil { tab.window.window.sheets.isEmpty && tab.session.pageURL == AskingTab.start })
        await tab.close()
    }

    @Test("When a page reloads or gives way to another one, the user is asked, too", arguments: [false, true])
    func replacedPage(isReload: Bool) async throws {
        let tab = try await AskingTab()
        let field = try #require(tab.field)
        func leave() {
            if isReload { tab.session.reload() } else { tab.host.runScript("location.replace", ["/list"], in: tab.session.id) }
        }
        leave()
        try #require(await waitUntil { tab.hasButton("Stay") })
        tab.pressInDialog("Stay")
        #expect(await waitUntil { tab.dialog == nil })
        #expect(tab.field === field && field.stringValue == "Ada")
        // A script cannot ask again until the user has done something.
        try tab.type("!")
        await tab.host.catchUp(with: tab.session)
        leave()
        #expect(await waitUntil { tab.hasButton("Leave") })
        tab.pressInDialog("Leave")
        #expect(await waitUntil { isReload ? tab.field?.stringValue.isEmpty == true : tab.session.pageURL?.path() == "/list" })
        #expect(tab.session.navigation.path.count == 1)
        await tab.close()
    }

    @Test("A page asks before another one comes in its place, and is as the user has left it after a step back", arguments: [false, true])
    func inPlace(isFromApp: Bool) async throws {
        let tab = try await AskingTab()
        let requests = Mutex(0)
        tab.host.registerDynamicRoute("/other") { _ in
            requests.withLock { $0 += 1 }
            return .vml("<NavigationStack><ScrollView><VStack><TextField prompt='Other' /></VStack></ScrollView></NavigationStack>")
        }
        for (button, isLeaving) in [("Stay", false), ("Leave", true)] {
            if isFromApp {
                tab.session.navigate(to: URL(string: "https://app.example/other")!)
            } else {
                tab.host.runScript("location.assign", ["/other"], in: tab.session.id)
            }
            try #require(await waitUntil { tab.hasButton(button) })
            #expect(requests.withLock { $0 } == 0)
            tab.pressInDialog(button)
            #expect(await waitUntil { tab.dialog == nil && (tab.session.pageURL?.path() == "/other") == isLeaving })
            if isLeaving { break }
            #expect(await waitUntil { tab.look == .filledIn }, "\(tab.look)")
            // A script cannot ask again until the user has done something. This key goes to the engine at once, so the answer has to be there.
            await tab.host.catchUp(with: tab.session)
            await tab.touch()
        }
        #expect(await waitUntil { tab.field?.stringValue.isEmpty == true })
        #expect(requests.withLock { $0 } == 1 && tab.session.navigation.path.count == 1)

        tab.session.goBack()
        #expect(await waitUntil { tab.look == .filledIn }, "\(tab.look)")
        #expect(tab.session.pageURL == AskingTab.form && tab.session.navigation.path.count == 1)
        await tab.close()
    }

    @Test("Another tab of the page is not a way out")
    func otherTab() async throws {
        let tab = try await AskingTab(isInTab: true)
        for name in ["other", "first"] {
            let tabView = try #require(tab.tabView)
            tab.session.editControl(tabView.id, state: .selection(values: [name]))
            tab.session.userHasChosen(tab: name, of: tabView)
            #expect(await waitUntil { tab.session.pageURL?.path() == (name == "first" ? "/form" : "/list") })
            #expect(tab.session.activeDialog == nil)
        }
        await tab.close()
    }

    @Test("The question waits while nobody sees the app")
    func background() async throws {
        let tab = try await AskingTab()
        try await tab.window.pressBack()
        try #require(await waitUntil { tab.hasButton("Stay") })
        for isVisible in [false, true] {
            tab.session.setVisibility(isVisible)
            tab.host.advanceClock(by: .seconds(600))
        }
        #expect(tab.hasButton("Stay") && tab.session.navigation.path.count == 1)
        tab.pressInDialog("Leave")
        #expect(await waitUntil { tab.session.pageURL == AskingTab.start })
        await tab.close()
    }

    @Test("While the question is open, nothing else leads out of the page, and no time counts")
    func openQuestion() async throws {
        let tab = try await AskingTab()
        let clock = Clock()
        tab.session.sleep = clock.pass
        tab.window.window.performClose(nil)
        try #require(await waitUntil { tab.hasButton("Stay") })
        tab.session.setStackItems([], in: .client(from: 0))
        clock.end()
        await tab.settle()
        #expect(tab.hasButton("Stay") && tab.isWindowOpen && tab.session.navigation.path.count == 1)
        tab.pressInDialog("Stay")
        #expect(await waitUntil { tab.dialog == nil })
        await tab.settle()
        #expect(tab.isWindowOpen && tab.session.navigation.path.count == 1)
        await tab.close()
    }

    // MARK: - What Is Around the Tab

    @Test("The window stays open until the user has answered", arguments: [false, true])
    func window(isInStackOfApp: Bool) async throws {
        // In a stack of the app, the form has a `FyreView` of its own, and the one of the first page is behind it.
        let tab = try await AskingTab(around: isInStackOfApp ? .stack : .window)
        let field = try #require(tab.field)
        tab.window.window.performClose(nil)
        try #require(await waitUntil { tab.hasButton("Stay") })
        tab.pressInDialog("Stay")
        #expect(await waitUntil { tab.dialog == nil })
        #expect(tab.isWindowOpen && tab.session.pageURL == AskingTab.form && tab.field === field)

        tab.window.window.performClose(nil)
        #expect(await waitUntil { tab.hasButton("Leave") })
        tab.pressInDialog("Leave")
        #expect(await waitUntil { !tab.isWindowOpen && tab.engine.session(for: tab.session.id) == nil })
        await tab.close()
    }

    @Test("The window closes at once if nobody has to be asked", arguments: [nil, "preventDefault"])
    func windowWithNothingToLose(listener: String?) async throws {
        let tab = try await AskingTab(listener: listener, isTouched: listener == nil)
        tab.window.window.performClose(nil)
        #expect(!tab.isWindowOpen)
        await tab.close()
    }

    @Test("An engine that says nothing does not keep the window open")
    func windowWithSilentEngine() async throws {
        let tab = try await AskingTab(listener: "hang")
        let clock = Clock()
        tab.session.sleep = clock.pass
        tab.window.window.performClose(nil)
        try #require(await waitUntil { clock.waits.contains(.seconds(2)) })
        #expect(tab.isWindowOpen)
        clock.end()
        #expect(await waitUntil { !tab.isWindowOpen && tab.engine.session(for: tab.session.id) == nil })
        await tab.close()
    }

    @Test("What the app has as the delegate of its window decides first, and hears of everything")
    func delegateOfWindow() async throws {
        let tab = try await AskingTab(listener: nil)
        let window = tab.window.window
        let delegate = WindowDelegate()
        window.delegate = delegate
        tab.host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: tab.session.id)
        #expect(await waitUntil { tab.session.navigation.entryThatCanAsk == 1 })
        await tab.settle()

        delegate.isClosable = false
        window.performClose(nil)
        await tab.settle()
        #expect(delegate.log == ["should close"] && tab.session.activeDialog == nil && tab.isWindowOpen)
        delegate.isClosable = true
        window.performClose(nil)
        try #require(await waitUntil { tab.hasButton("Stay") })
        tab.pressInDialog("Stay")
        #expect(await waitUntil { tab.dialog == nil })

        tab.host.runScript("removeEventListener", ["beforeunload"], in: tab.session.id)
        #expect(await waitUntil { window.delegate === delegate })
        window.performClose(nil)
        #expect(delegate.log == ["should close", "should close", "should close", "will close"] && !tab.isWindowOpen)
        await tab.close()
    }

    @Test("A page in a stack of the app stays as it is until the user has answered", arguments: [
        (true, "en", "Back", "Leave", "Stay"), (false, "de", "Zurück", "Verlassen", "Bleiben"),
    ])
    func stackOfApp(isFirst: Bool, language: String, back: String, leave: String, stay: String) async throws {
        // The first page leads back to the app, and the next one to the first one.
        let tab = try await AskingTab(language: language, around: .stack, startsWithForm: isFirst)
        let (field, scrollView) = (try #require(tab.field), try #require(tab.scrollView))
        for (button, isLeaving) in [(stay, false), (leave, true)] {
            // Another button stands in for the one of the system.
            #expect(await waitUntil { tab.window.backItem == nil && tab.backButton(back) != nil })
            #expect(tab.backButton(back)?.press() == true)
            try #require(await waitUntil { tab.hasButton(button) })
            tab.pressInDialog(button)
            #expect(await waitUntil { tab.dialog == nil })
            if isLeaving { break }
            #expect(await waitUntil { tab.look == .filledIn }, "\(tab.look)")
            #expect(tab.field === field && tab.scrollView === scrollView)
        }
        #expect(await waitUntil { tab.field == nil && tab.app.showsPage != isFirst })
        #expect((tab.engine.session(for: tab.session.id) == nil) == isFirst)
        #expect(await waitUntil { (tab.window.backItem == nil) == isFirst })
        await tab.close()
    }

    @Test("Nothing holds on to a tab that the app has shown", arguments: [false, true])
    func memory(isInStackOfApp: Bool) async throws {
        weak var session: FyreTabSession?
        do {
            let tab = try await AskingTab(around: isInStackOfApp ? .stack : .sheet)
            session = tab.session
            await tab.close()
        }
        #expect(await waitUntil { session == nil })
    }

    @Test("A closed tab holds nothing of the page that the user was leaving, also if the app keeps the tab")
    func closedWhileLeaving() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Start</Text>")
        host.registerRoute("/form", vml: "<ScrollView id=\"list\"><Text>Row</Text></ScrollView>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: AskingTab.start)
        session.navigate(to: AskingTab.form, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 && session.pageURL == AskingTab.form })
        weak let list = session.store.root?.descendant(withID: "list")
        session.geometry.updateScroll(try #require(list).id, metrics: FyreScrollMetrics(offsetY: 120), isFromUser: true)

        // The engine has had no time to answer yet.
        session.setStackItems([], in: .client(from: 0))
        await engine.closeTab(session)
        #expect(await waitUntil { list == nil })
        #expect(session.isInvalidated)
        await engine.shutdown()
    }

    /// If the sheet has a button with `keyboardShortcut(.cancelAction)`, SwiftUI lets Escape press that while the cursor is in no text, and
    /// nothing closes.
    @Test("Escape and Command-Period do what SwiftUI does on a sheet of the app, but it only closes after the user has answered", arguments: [
        ("\u{1b}", true), ("\u{1b}", false), (".", true),
    ], [(true, true), (true, false), (false, true)])
    func sheetOfApp(press: (key: String, isInField: Bool), sheet: (isAsking: Bool, hasButton: Bool)) async throws {
        let ((key, isInField), (isAsking, hasButton)) = (press, sheet)
        let tab = try await AskingTab(isTouched: isAsking, around: .sheet, hasCancelButton: hasButton, startsWithForm: true)
        if hasButton, key == "\u{1b}", !isInField {
            try await tab.pressToClose(key, isInField: isInField)
            #expect(await waitUntil { tab.app.cancels == 1 })
            await tab.settle()
            #expect(tab.app.showsPage && tab.window.window.sheets.count == 1 && tab.dialog == nil)
            return await tab.close()
        }
        for button in isAsking ? ["Stay", "Leave"] : [] {
            try await tab.pressToClose(key, isInField: isInField)
            let isAsked = await waitUntil { tab.hasButton(button) }
            try #require(isAsked, "\(button), page: \(tab.app.showsPage), sheets: \(tab.window.window.sheets.count), \(tab.textsOfDialog)")
            #expect(tab.app.showsPage && tab.window.window.sheets.count == 1)
            tab.pressInDialog(button)
            #expect(await waitUntil { tab.dialog == nil })
        }
        if !isAsking { try await tab.pressToClose(key, isInField: isInField) }
        #expect(await waitUntil { !tab.app.showsPage && tab.window.window.sheets.isEmpty })
        #expect(tab.app.cancels == 0)
        #expect(!isAsking || tab.engine.session(for: tab.session.id) == nil)
        await tab.close()
    }

    @Test("The window asks itself about a page that the app does not show right now", arguments: words)
    func hiddenPage(language: String, question: String, leave: String, stay: String) async throws {
        let tab = try await AskingTab(language: language)
        tab.app.showsPage = false
        #expect(await waitUntil { tab.field == nil })
        for (button, isClosed) in [(stay, false), (leave, true)] {
            tab.window.window.performClose(nil)
            try #require(await waitUntil { tab.hasButton(button) })
            #expect(tab.textsOfDialog.contains(question), "\(tab.textsOfDialog)")
            tab.pressInDialog(button)
            #expect(await waitUntil { tab.dialog == nil && tab.isWindowOpen != isClosed })
            #expect((tab.engine.session(for: tab.session.id) == nil) == isClosed)
        }
        await tab.close()
    }

    @Test("Before the app quits, its pages ask, but its delegate decides first")
    func endOfApp() async throws {
        let app = NSApplication.shared
        let (delegate, quitApp) = (AppDelegate(), FyreWindowGuard.quitApp)
        app.delegate = delegate
        func decide() -> NSApplication.TerminateReply? { app.delegate?.applicationShouldTerminate?(app) }
        var decisions: [NSApplication.TerminateReply?] = []
        FyreWindowGuard.quitApp = { decisions.append(decide()) }
        defer {
            app.delegate = nil
            FyreWindowGuard.quitApp = quitApp
        }
        let tab = try await AskingTab()
        delegate.answer = .terminateCancel
        #expect(decide() == .terminateCancel)
        await tab.settle()
        #expect(tab.session.activeDialog == nil && delegate.questions == 1)

        delegate.answer = .terminateNow
        for (button, isLeaving) in [("Stay", false), ("Leave", true)] {
            #expect(decide() == .terminateCancel)
            try #require(await waitUntil { tab.hasButton(button) })
            tab.pressInDialog(button)
            #expect(await waitUntil { tab.dialog == nil && (tab.engine.session(for: tab.session.id) == nil) == isLeaving })
        }
        // The app quits by itself now, and its delegate is not asked again. The system opens this window again the next time.
        #expect(await waitUntil { decisions == [.terminateNow] })
        #expect(delegate.questions == 3 && app.delegate === delegate && tab.isWindowOpen)
        #expect(decide() == .terminateNow)
        await tab.close()
    }

    @Test("A script closes only a window that it may close", arguments: [false, true])
    func windowClosedByScript(isScriptClosable: Bool) async throws {
        let tab = try await AskingTab(isScriptClosable: isScriptClosable)
        tab.host.runScript("window.close", in: tab.session.id)
        if isScriptClosable {
            try #require(await waitUntil { tab.hasButton("Leave") })
            tab.pressInDialog("Leave")
            #expect(await waitUntil { !tab.isWindowOpen && tab.engine.session(for: tab.session.id) == nil })
        } else {
            #expect(await waitUntil { tab.session.debugDiagnostics.contains { $0.message.contains("window.close()") } })
            #expect(tab.isWindowOpen && tab.session.activeDialog == nil)
        }
        await tab.close()
    }

    @Test("A window that a script has opened can also be closed by a script")
    func windowOpenedByScript() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/form", vml: "<Text>Form</Text>")
        let engine = FyreEngine(host: host)
        let window = HostedWindow(
            FyreView(window: FyreWindowOpenRequest(url: AskingTab.form), engine: engine), size: CGSize(width: 300, height: 200)
        )
        #expect(await waitUntil { engine.session(for: 1)?.hasRenderedBody == true })
        host.runScript("window.close", in: 1)
        #expect(await waitUntil { !window.window.isVisible && engine.session(for: 1) == nil })
        window.close()
        await engine.shutdown()
    }

    @Test("An app that closes a tab itself can ask, too")
    func closingByApp() async throws {
        let tab = try await AskingTab()
        for (button, isClosed) in [("Stay", false), ("Leave", true)] {
            let closing = Task { await tab.engine.closeTab(tab.session, promptUnload: true) }
            try #require(await waitUntil { tab.hasButton(button) })
            tab.pressInDialog(button)
            #expect(await closing.value == isClosed)
            #expect((tab.engine.session(for: tab.session.id) == nil) == isClosed)
        }
        await tab.close()
    }

    // MARK: - The User Has Already Gone

    /// How the engine says that the page stays, after the user has left it.
    enum News: CaseIterable {
        /// The page has begun to listen in the last moment.
        case question
        /// The server has nothing to show, for example.
        case noStep
        case failure
    }

    @Test("The page comes back as it was, with its text, its cursor and its scroll position", arguments: News.allCases)
    func tooLate(news: News) async throws {
        let tab = try await TestTab(.stack("<Text>Start</Text>"))
        try tab.show(.stack(AskingTab.content), key: "form", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("form") && tab.field != nil })
        await tab.settle()
        try tab.fillIn()
        #expect(await waitUntil { tab.knowsWhatUserHasDone })
        var hasWaited = false
        let wait = tab.session.sleep
        tab.session.sleep = { duration in
            await wait(duration)
            if duration == .milliseconds(300) { hasWaited = true }
        }

        try await tab.window.pressBack()
        #expect(await waitUntil { tab.field == nil && !tab.session.hasMountedDestination && !tab.host.recordedNavigations.isEmpty })
        #expect(tab.host.recordedNavigations.map(\.action) == [.returnToEntry(key: "home", url: URL(string: "https://fyre.local/home")!, left: ["form"])])
        switch news {
        case .question: tab.host.emitDialog(FyreDialogRequest(id: 1, tabID: tab.session.id, kind: .leavePage))
        case .noStep: tab.event(.sameDocumentTraverse, key: "form", index: 1)
        case .failure: tab.fail()
        }
        try #require(await waitUntil { tab.isTopOfStack("form") && tab.field?.stringValue == "Ada" })
        #expect((tab.session.lastNavigationError != nil) == (news == .failure))
        // Nobody answers faster than the client looks for the keyboard.
        #expect(await waitUntil { hasWaited })
        if news == .question {
            #expect(await waitUntil { tab.session.activeDialog?.kind == .leavePage })
            #expect(await waitUntil { tab.window.window.sheets.count == 1 })
            tab.session.respondToDialog(.dismissed)
            #expect(await waitUntil { tab.host.recordedDialogResponses.map(\.response) == [.dismissed] })
            tab.event(.sameDocumentTraverse, key: "form", index: 1)
            #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        }
        #expect(await waitUntil { tab.look == .filledIn }, "\(tab.look)")
        #expect(await staysTrue { tab.look == .filledIn }, "\(tab.look)")
        #expect(!tab.session.page(for: tab.session.navigation.topEntry).isFrozen)

        // The user can go on, and go back.
        try tab.type("!")
        #expect(await waitUntil { tab.texts.last == "A!da" })
        try await tab.window.pressBack()
        #expect(await waitUntil { tab.host.recordedNavigations.count == 2 })
        try tab.show(.stack("<Text>Start</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        await tab.close()
    }

    @Test("After a late question, a yes leads to where the user wanted to go")
    func lateYes() async throws {
        let tab = try await TestTab(.stack("<Text>Start</Text>"))
        try tab.show(.stack("<Text>List</Text>"), key: "list", index: 1)
        try tab.show(.stack(AskingTab.content), key: "form", index: 2)
        #expect(await waitUntil { tab.isTopOfStack("form") })
        await tab.settle()

        tab.session.setStackItems([], in: tab.stackID)
        #expect(await waitUntil { !tab.host.recordedNavigations.isEmpty })
        let home = URL(string: "https://fyre.local/home")!
        #expect(tab.host.recordedNavigations.map(\.action) == [.returnToEntry(key: "home", url: home, left: ["form", "list"])])
        tab.host.emitDialog(FyreDialogRequest(id: 1, tabID: tab.session.id, kind: .leavePage))
        try #require(await waitUntil { tab.session.activeDialog != nil && tab.isTopOfStack("form") })
        tab.session.respondToDialog(.accepted(text: nil))
        try tab.show(.stack("<Text>Start</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.session.navigation.path.isEmpty })
        await tab.close()
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    var answer = NSApplication.TerminateReply.terminateNow
    private(set) var questions = 0

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        questions += 1
        return answer
    }
}

@MainActor
private final class WindowDelegate: NSObject, NSWindowDelegate {
    var isClosable = true
    private(set) var log: [String] = []

    func windowShouldClose(_ window: NSWindow) -> Bool {
        log.append("should close")
        return isClosable
    }

    func windowWillClose(_ notification: Notification) { log.append("will close") }
}

/// Lets time pass only when the test wants it.
@MainActor
private final class Clock {
    private(set) var waits: [Duration] = []
    private var isOver = false

    func pass(_ duration: Duration) async {
        waits.append(duration)
        _ = await waitUntil(timeout: .seconds(3600)) { duration < .seconds(1) || isOver || Task.isCancelled }
    }

    func end() { isOver = true }
}

/// A form as the user sees it. Without the focus, there is no cursor.
private struct Look: Equatable {
    /// How the user has left the form.
    static let filledIn = Look(text: "Ada", cursor: 1, scrolled: 120)

    var text: String?
    var cursor: Int?
    var scrolled: Int?
}

extension Look {
    @MainActor
    fileprivate init(_ field: NSTextField?, _ scrollView: NSScrollView?) {
        self.init(
            text: field?.stringValue,
            cursor: field?.currentEditor()?.selectedRange.location,
            scrolled: scrollView.map { Int($0.contentView.bounds.minY.rounded()) }
        )
    }
}

extension TestTab {
    fileprivate var field: NSTextField? { window.all(NSTextField.self).first(where: \.isEditable) }
    private var scrollView: NSScrollView? { scrollViews.first { ($0.documentView?.frame.height ?? 0) > $0.frame.height } }

    /// The user types, puts the cursor behind the first letter, and scrolls.
    fileprivate func fillIn() throws {
        try type("Ada")
        field?.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
        let scrollView = try #require(scrollView)
        _ = scroll(scrollView, to: 120)
    }

    /// The client hears of the cursor and the scroll position a moment later.
    fileprivate var knowsWhatUserHasDone: Bool {
        window.layout()
        let field = session.pendingFocusNodeID.flatMap(session.store.node(for:))
        return field?.selectedPositions == 1..<1 && !session.scrolledContainers.isEmpty
    }

    /// What the user sees in the form now.
    fileprivate var look: Look {
        window.layout()
        return Look(field, scrollView)
    }

    fileprivate func type(_ text: String) throws {
        let field = try #require(field)
        if field.currentEditor() == nil { window.window.makeFirstResponder(field) }
        for letter in text { window.press(KeyEquivalent(letter)) }
    }
}

/// The app around a tab. It can show something else in its place, for example in another tab of its own.
@Observable
@MainActor
private final class AppAround {
    enum Place {
        case window, stack, sheet
    }

    let place: Place
    /// Whether the sheet has a button for Escape.
    let hasCancelButton: Bool
    var showsPage = true
    /// How often the user has pressed the button of the app.
    var cancels = 0

    init(_ place: Place, hasCancelButton: Bool) { (self.place, self.hasCancelButton) = (place, hasCancelButton) }
}

private struct AppAroundView: View {
    @Bindable var app: AppAround
    let session: FyreTabSession

    var body: some View {
        switch app.place {
        case .window:
            if app.showsPage { FyreView(session: session) } else { SwiftUI.Text("Something else") }
        case .stack:
            SwiftUI.NavigationStack {
                SwiftUI.Text("My App").navigationDestination(isPresented: $app.showsPage) { FyreView(session: session) }
            }
        case .sheet:
            SwiftUI.Text("My App").sheet(isPresented: $app.showsPage) {
                SwiftUI.VStack {
                    FyreView(session: session)
                    if app.hasCancelButton { SwiftUI.Button("Cancel") { app.cancels += 1 }.keyboardShortcut(.cancelAction) }
                }
                .frame(width: 360, height: 300)
            }
        }
    }
}

/// A tab with a form that the user has begun to fill in, in front of the first page. The engine is the one of the tests.
@MainActor
private final class AskingTab {
    nonisolated static let start = URL(string: "https://app.example/")!
    nonisolated static let form = URL(string: "https://app.example/form")!
    nonisolated static let content = """
    <ScrollView><VStack><TextField id="field" prompt="Name" />\((1...60).map { "<Text>Row \($0)</Text>" }.joined())</VStack></ScrollView>
    """

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let app: AppAround
    let window: HostedWindow<AnyView>
    private let isOnSheet: Bool

    /// `listener` is what the script of the form does when it hears `beforeunload`.
    init(
        language: String = "en", listener: String? = "preventDefault", isTouched: Bool = true, pagesBefore: [String] = [],
        hint: FyrePresentationHint? = nil, isInTab: Bool = false, isScriptClosable: Bool = false,
        around place: AppAround.Place = .window, hasCancelButton: Bool = true, startsWithForm: Bool = false
    ) async throws {
        app = AppAround(place, hasCancelButton: hasCancelButton)
        isOnSheet = hint != nil || place == .sheet
        func page(_ content: String) -> String {
            let stack = "<NavigationStack>\(content)</NavigationStack>"
            guard isInTab else { return stack }
            return """
            <TabView id="tabs"><Tab title="First" value="first">\(stack)</Tab><Tab title="Other" value="other">\(stack)</Tab></TabView>
            """
        }
        host.registerRoute("/", vml: page("<Text>Start</Text>"))
        host.registerRoute("/list", vml: page("<Text>List</Text>"))
        host.registerRoute("/form", vml: page(Self.content))
        host.setTime(Date(timeIntervalSince1970: 0))
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: startsWithForm ? Self.form : Self.start, isScriptClosable: isScriptClosable)
        let view = AppAroundView(app: app, session: session)
        window = HostedWindow(
            AnyView(view.environment(\.locale, Locale(identifier: language))), size: CGSize(width: 420, height: 400)
        )
        #expect(await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared })

        if isInTab {
            // The other tab has a page of its own.
            session.userHasChosen(tab: "other", of: try #require(tabView))
            try await open(URL(string: "https://app.example/list")!)
            session.userHasChosen(tab: "first", of: try #require(tabView))
        }
        for path in pagesBefore { try await open(URL(string: "https://app.example\(path)")!) }
        if let hint {
            _ = host.loadVML(page(Self.content), into: session.id, url: Self.form, presentationHint: hint)
            #expect(await waitUntil { self.window.window.sheets.count == 1 && self.session.pageURL == Self.form })
        } else if !startsWithForm {
            try await open(Self.form)
        }
        if let listener { host.runScript("addEventListener", ["beforeunload", listener], in: session.id) }
        guard isTouched else { return }
        if isOnSheet || isInTab {
            // The field is on a sheet or in a tab, so the engine hears of a key itself.
            await touch()
        } else {
            #expect(await waitUntil { self.field != nil })
            try type("Ada")
            field?.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
            await window.scroll(try #require(scrollView), by: 120)
            await settle()
        }
        // Until the engine has said this, a step back is a normal one. A window or a sheet closes as always until the views know it.
        #expect(await waitUntil { listener == nil || self.session.navigation.entryThatCanAsk != nil && self.isHeld })
    }

    /// Whether the client asks before the window around the page closes, or the sheet of the app.
    private var isHeld: Bool {
        let around = app.place == .sheet ? window.window.sheets.first : window.window
        return views(WindowHolder.HolderView.self, in: around).contains(where: \.canAsk)
    }

    func close() async {
        if let dialog { dialog.sheetParent?.endSheet(dialog) }
        window.close()
        await engine.shutdown()
    }

    private func open(_ url: URL) async throws {
        session.navigate(to: url, presentationHint: .push)
        #expect(await waitUntil { self.session.pageURL == url && self.session.navigation.activeURL == url })
        await settle()
    }

    func touch() async {
        await host.dispatchInput(tabID: session.id, event: .key(nodeID: nil, key: "a", code: "KeyA", isDown: true, modifiers: []))
    }

    // MARK: The Page

    var isWindowOpen: Bool { window.window.isVisible }
    /// The back button with this name, whoever has made it.
    func backButton(_ name: String) -> AccessibilityElement? {
        window.toolbarAccessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") && $0.label == name }
    }
    var items: [FyreStackItem] { session.stackItems(in: .client(from: 0)) }
    var tabView: FyreNode? { session.store.navigationContainers.first { $0.tagName == "TabView" } }
    var field: NSTextField? { window.all(NSTextField.self).first(where: \.isEditable) }
    var scrollView: NSScrollView? {
        window.all(NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.frame.height }
    }

    func type(_ text: String) throws {
        let field = try #require(field)
        if field.currentEditor() == nil { window.window.makeFirstResponder(field) }
        for letter in text { window.press(KeyEquivalent(letter)) }
    }

    /// Presses Escape, or Command and a period, on a sheet. Whoever listens to all keys of the app hears it first.
    func pressToClose(_ key: String, isInField: Bool) async throws {
        let isThere = await waitUntil { window.window.sheets.first.map { !views(NSTextField.self, in: $0).isEmpty } == true }
        #expect(isThere)
        let sheet = try #require(window.window.sheets.first)
        sheet.makeFirstResponder(isInField ? views(NSTextField.self, in: sheet).first(where: \.isEditable) : nil)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: key == "." ? .command : [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "." ? 47 : 53
        )
        event.map(NSApplication.shared.sendEvent)
    }

    /// What the user sees in the form now.
    var look: Look {
        window.layout()
        return Look(field, scrollView)
    }

    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return window.all(NSScrollView.self).map(\.contentView.bounds)
        }
    }

    // MARK: The Question

    /// The window of the question, on the page or on its sheet.
    var dialog: NSWindow? { (isOnSheet ? window.window.sheets.first : window.window)?.sheets.first }

    private func views<Found: NSView>(_ type: Found.Type, in window: NSWindow?) -> [Found] {
        var found: [Found] = []
        var views = [window?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? Found { found.append(view) }
            views += view.subviews.reversed()
        }
        return found
    }

    var textsOfDialog: [String] { views(NSTextField.self, in: dialog).map(\.stringValue).filter { !$0.isEmpty } }

    func hasButton(_ title: String) -> Bool { views(NSButton.self, in: dialog).contains { $0.title == title } }

    func pressInDialog(_ title: String) { views(NSButton.self, in: dialog).first { $0.title == title }?.performClick(nil) }
}
#endif
