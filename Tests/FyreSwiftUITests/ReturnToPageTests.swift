#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine keeps the last pages and remembers where each scroll view was. The client has to keep up with it.
@MainActor
@Suite("Coming back to a page", .oneAtATime)
struct ReturnToPageTests {
    typealias Container = KeptPageTests.Container

    /// What is gone when the user comes back.
    enum Loss: CaseIterable {
        case nothing, views, viewsAndPageOfEngine
        /// The system has ended the app and started it again.
        case app
    }

    enum Way: CaseIterable {
        case byScript, byHand, twoSteps
    }

    @Test("The text in a field is still there, with the cursor where it was", arguments: Way.allCases, [false, true])
    func text(way: Way, isOffline: Bool) async throws {
        let tab = try await EngineTab("<VStack><TextField id=\"field\" /><Text>Form</Text></VStack>")
        try await tab.type("tea")
        let field = try #require(tab.field)
        field.currentEditor()?.selectedRange = NSRange(location: 2, length: 0)
        let node = try #require(tab.node("field"))

        await tab.openHelp()
        if way == .twoSteps { await tab.openHelp(at: EngineTab.moreHelp) }
        if isOffline { tab.host.setSimulatedOffline(true) }
        switch way {
        case .byScript: tab.session.goBack()
        case .byHand: tab.session.navigation.path = []
        case .twoSteps: await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        }
        #expect(await tab.isBack())
        #expect(tab.field === field)
        #expect(tab.node("field") === node)
        #expect(field.stringValue == "tea")
        #expect(await tab.keepsCursor(at: 2))
        tab.window.press("x")
        #expect(await waitUntil { tab.textOfEngine == "texa" })
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("The field also gets the keyboard back if the page that closes had it")
    func keyboardOfClosedPage() async throws {
        let tab = try await EngineTab(pages: [
            "/home": EngineTab.stack("<VStack><TextField id='field' /><Text>Form</Text></VStack>"),
            EngineTab.help.path: EngineTab.stack("<Text>Help</Text>"),
            EngineTab.moreHelp.path: EngineTab.stack("<TextField id='question' />"),
        ])
        try await tab.type("tea")
        let field = try #require(tab.field)
        await tab.openHelp()
        tab.session.navigate(to: EngineTab.moreHelp, presentationHint: .push)
        #expect(await waitUntil { tab.window.layout(); return tab.node("question") != nil && tab.field != nil && !tab.isFrozen })
        try await tab.type("why")
        await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        #expect(await tab.isBack())
        #expect(tab.field === field)
        #expect(await tab.keepsKeyboard(in: field))
        await tab.close()
    }

    @Test("Every text control has the keyboard again after a step over two pages", arguments: [
        "<TextField id='text' />", "<SecureField id='text' />", "<TextEditor id='text' />",
    ])
    func twoPages(control: String) async throws {
        let tab = try await EngineTab("<VStack>\(control)<Text>Form</Text></VStack>")
        let view: NSView = try #require(tab.field ?? tab.textView)
        tab.window.window.makeFirstResponder(view)
        #expect(await waitUntil { tab.session.pendingFocusNodeID == tab.node("text")?.id })
        await tab.openHelp()
        await tab.openHelp(at: EngineTab.moreHelp)
        await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        #expect(await tab.isBack())
        #expect(await tab.keepsKeyboard(in: view))
        tab.window.press("x")
        #expect(await waitUntil { ((view as? NSTextField)?.stringValue ?? (view as? NSTextView)?.string) == "x" })
        await tab.close()
    }

    /// What the user or a script does to get back to the page.
    enum Return: CaseIterable {
        case backButton, historyBack, historyBackTwice, sheetCloses
    }

    /// With `isLate`, the client looks for the keyboard before SwiftUI has given it to anyone, as on a slow Mac.
    @Test("A field out of sight has the keyboard again, too, and the page stays where it is", arguments: Return.allCases, [false, true])
    func fieldOutOfSight(way: Return, isLate: Bool) async throws {
        let rows = (1...60).map { "<Text>Row \($0)</Text>" }.joined()
        let tab = try await EngineTab("<ScrollView><VStack><TextField id='field' />\(rows)</VStack></ScrollView>")
        try await tab.type("tea")
        let field = try #require(tab.field)
        await tab.scroll(by: 300)
        let place = try #require(tab.scrollView).contentView.bounds.minY
        #expect(!field.visibleRect.intersects(field.bounds))

        if way == .sheetCloses {
            tab.session.navigate(to: EngineTab.help, presentationHint: .sheet)
            #expect(await waitUntil { tab.window.window.sheets.count == 1 && tab.session.navigation.modals.count == 1 && !tab.isFrozen })
        } else {
            await tab.openHelp()
            if way == .historyBackTwice { await tab.openHelp(at: EngineTab.moreHelp) }
        }
        if isLate {
            let wait = tab.session.sleep
            tab.session.sleep = { if $0 != .milliseconds(300) { await wait($0) } }
        }
        switch way {
        case .backButton: try await tab.window.pressBack()
        case .historyBack: await tab.host.goHistory(tabID: tab.session.id, delta: -1)
        case .historyBackTwice: await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        case .sheetCloses: tab.session.navigation.modals.removeLast()
        }
        #expect(await tab.isBack())
        #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        #expect(await tab.keepsKeyboard(in: field))
        #expect(tab.scrollView?.contentView.bounds.minY == place)
        await tab.close()
    }

    @Test("A field that a script has just focused keeps the keyboard when the page jumps away from it")
    func jump() async throws {
        let rows = (1...60).map { "<Text>Row \($0)</Text>" }.joined()
        let tab = try await EngineTab("<ScrollView><VStack><TextField id='field' />\(rows)</VStack></ScrollView>")
        let field = try #require(tab.field), node = try #require(tab.node("field")), scrollNode = try #require(tab.scrollNode)
        tab.host.emitOps(tabID: tab.session.id, ops: [.setFocus(nodeID: node.id)])
        #expect(await waitUntil { tab.fieldWithKeyboard === field })
        tab.host.emitOps(tabID: tab.session.id, ops: [.scrollTo(nodeID: scrollNode.id, x: 0, y: 300)])
        #expect(await waitUntil { !field.visibleRect.intersects(field.bounds) })
        #expect(await tab.keepsKeyboard(in: field))
        await tab.close()
    }

    /// What somebody does before the client gives the field the keyboard with AppKit (#429).
    enum Meanwhile: CaseIterable {
        case nothing, key, clickOnNothing, clickOnOther, script
    }

    /// SwiftUI can have answered before that, on macOS 26 more often than not. The end is the same then.
    @Test("A field that gets the keyboard late takes it from nobody", arguments: Meanwhile.allCases)
    func lateKeyboard(meanwhile: Meanwhile) async throws {
        let tab = try await EngineTab("<VStack><TextField id='other' /><TextField id='field' /><Text>Form</Text></VStack>")
        let fields = tab.window.all(NSTextField.self).filter(\.isEditable)
        #expect(fields.count == 2)
        let field = try #require(fields.last), other = try #require(fields.first)
        tab.window.window.makeFirstResponder(field)
        #expect(await waitUntil { tab.session.pendingFocusNodeID == tab.node("field")?.id })
        await tab.openHelp()
        await tab.openHelp(at: EngineTab.moreHelp)

        var isWaiting = false
        let wait = tab.session.sleep
        tab.session.sleep = { duration in
            if duration == .milliseconds(300) { isWaiting = true }
            await wait(duration)
        }
        await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        #expect(await waitUntil { isWaiting && other.window != nil })
        switch meanwhile {
        case .nothing: break
        case .key: tab.window.send(.keyDown, typing: "x", keyCode: kVK_ANSI_X)
        case .clickOnNothing, .clickOnOther:
            // The app sees each click before the window does, but one of a test goes only to the window.
            tab.clickNothing()
            if meanwhile == .clickOnOther { tab.click(other, x: 6) } else { tab.window.click(content: CGRect(x: 2, y: 390, width: 2, height: 2)) }
        case .script:
            let node = try #require(tab.node("other"))
            tab.host.emitOps(tabID: tab.session.id, ops: [.setFocus(nodeID: node.id)])
        }
        let goal = switch meanwhile {
        case .nothing, .key, .clickOnNothing: field
        case .clickOnOther, .script: other
        }
        // Nothing moves it afterwards. SwiftUI could still answer an older request.
        #expect(await tab.keepsKeyboard(in: goal))
        #expect(await waitUntil { tab.session.pendingFocusNodeID == tab.node(goal === field ? "field" : "other")?.id })
        await tab.close()
    }

    enum TextControl: String, CaseIterable {
        case field = "<TextField id='text' value='tea ime' />"
        case editor = "<TextEditor id='text' value='tea ime' />"
        case markdownEditor = "<TextEditor id='text' value='**tea** ime' format='markdown' />"
    }

    @Test("The cursor is where it was, and the engine hears what the user does next", arguments: TextControl.allCases, [Loss.nothing, .views])
    func cursor(control: TextControl, loss: Loss) async throws {
        let tab = try await EngineTab("<VStack>\(control.rawValue)<Text>Form</Text></VStack>")
        /// The engine counts in the Markdown.
        func isKnown(_ position: Int) -> Bool {
            let marks = control != .markdownEditor ? 0 : position > 3 ? 4 : 2
            return tab.node("text")?.selectedPositions == position + marks..<position + marks
        }
        tab.window.window.makeFirstResponder(tab.field ?? tab.textView)
        #expect(await waitUntil { tab.session.pendingFocusNodeID == tab.node("text")?.id })
        tab.textView?.setSelectedRange(NSRange(location: 4, length: 0))
        // The engine only learns with an edit where the cursor is.
        tab.window.press("t")
        #expect(await waitUntil { isKnown(5) && tab.textOfEngine?.hasSuffix(" time") == true })

        await tab.openHelp()
        try await tab.lose(loss)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await tab.keepsCursor(at: 5))
        #expect(isKnown(5))
        tab.textView?.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(await waitUntil { isKnown(1) })
        tab.window.press("x")
        #expect(await waitUntil { tab.textOfEngine?.contains("txea") == true })
        await tab.close()
    }

    @Test("A cursor behind the text stays there, so what the user types next does not replace the text")
    func cursorBehindTheText() async throws {
        let tab = try await EngineTab("<VStack><TextField id='field' value='tea' /><Text>Form</Text></VStack>")
        tab.click(try #require(tab.field), x: 100)
        #expect(await tab.keepsCursor(at: 3))
        // Without a selection, the cursor is at the end. So this is no news for the page.
        #expect(tab.node("field")?.selectedPositions == nil)
        await tab.openHelp()
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await tab.keepsCursor(at: 3))
        await tab.close()
    }

    @Test("A script puts messages next to the stack of the page, and the user loses nothing, also after another page")
    func messagesNextToStack() async throws {
        let rows = (0..<100).map { "<Text>Row \($0)</Text>" }.joined()
        let tab = try await EngineTab("<VStack><Form><TextField id='field' /></Form><List>\(rows)</List></VStack>")
        await tab.scroll(by: 500)
        try await tab.type("tea")
        let field = try #require(tab.field)
        let scrollView = try #require(tab.scrollView)
        let position = scrollView.contentView.bounds.minY
        field.currentEditor()?.selectedRange = NSRange(location: 2, length: 0)
        func expectNoLoss() async {
            #expect(await tab.keepsCursor(at: 2))
            #expect(tab.field === field && field.stringValue == "tea")
            #expect(tab.scrollView === scrollView && scrollView.contentView.bounds.minY == position)
        }

        let body = try #require(tab.session.store.root)
        let stack = try #require(body.children.first)
        let messages = try ["Above", "Below"].map { text in
            var id = try #require(tab.host.allocateNodeIDs(count: 3, in: tab.session.id))
            let document = try LocalVMLParser.parse("<Text>\(text)</Text>", manifest: .standard, startingNodeID: &id)
            return try #require(document.children.first)
        }
        tab.host.emitOps(tabID: tab.session.id, ops: [
            .insertSubtree(parentID: body.id, previousSiblingID: nil, node: messages[0]),
            .insertSubtree(parentID: body.id, previousSiblingID: stack.id, node: messages[1]),
        ])
        #expect(await waitUntil { body.children.count == 3 })
        await expectNoLoss()

        await tab.openHelp()
        tab.session.goBack()
        #expect(await tab.isBack())
        await expectNoLoss()

        tab.host.emitOps(tabID: tab.session.id, ops: messages.map { .removeNode(nodeID: $0.id) })
        #expect(await waitUntil { tab.session.store.root?.children.count == 1 })
        await expectNoLoss()
        await tab.close()
    }

    @Test("What the engine has not heard does not stay in the field")
    func lostEdit() async throws {
        let tab = try await EngineTab("<VStack><TextField id=\"field\" /><Text>Form</Text></VStack>")
        try await tab.type("tea")
        let node = try #require(tab.node("field"))
        // The engine opens the next page before it hears of the last letter.
        tab.session.navigate(to: EngineTab.help, presentationHint: .push)
        tab.window.press("s")
        #expect(node.typedText == "teas")
        #expect(await waitUntil { tab.session.navigation.path.count == 1 })

        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { tab.field?.stringValue == "tea" })
        #expect(await tab.keepsKeyboard(in: tab.field))
        try await tab.type("pot")
        #expect(await waitUntil { tab.textOfEngine == "teapot" })
        await tab.close()
    }

    @Test("Every scroll view is where it was", arguments: Container.allCases, Loss.allCases)
    func position(container: Container, loss: Loss) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        let scrollView = try #require(tab.scrollView)
        // A row begins here.
        await tab.scroll(by: 1504)
        let row = await tab.firstRow()
        let position = scrollView.contentView.bounds.minY
        #expect(position > 1400)

        await tab.openHelp()
        try await tab.lose(loss)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect((tab.scrollView === scrollView) == (loss == .nothing))
        #expect(await waitUntil { abs((tab.scrollView?.contentView.bounds.minY ?? 0) - position) < 50 })
        await tab.settle()
        if loss == .nothing { #expect(scrollView.contentView.bounds.minY == position) }
        let rowNow = await tab.firstRow()
        #expect(rowNow == row)

        // The engine knows all of it again, and nothing moves the view afterwards.
        let last = tab.scrollView?.contentView.bounds.minY
        await tab.openHelp()
        try await tab.lose(loss)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { abs((tab.scrollView?.contentView.bounds.minY ?? 0) - (last ?? 0)) < 5 })
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    /// SwiftUI has built its views again.
    @Test("A page with a stack in each tab is where it was, too", arguments: Container.allCases)
    func positionInTab(container: Container) async throws {
        let list = EngineTab.stack(container.page(rows: (0..<200).map { "Row \($0)" }))
        let tab = try await EngineTab("<TabView><Tab title='Inbox'>\(list)</Tab></TabView>")
        let scrollView = try #require(tab.scrollView)
        await tab.scroll(by: 1500)
        let row = await tab.firstRow()
        let position = scrollView.contentView.bounds.minY
        #expect(position > 1400)

        await tab.openHelp()
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { abs((tab.scrollView?.contentView.bounds.minY ?? 0) - position) < 50 })
        await tab.settle()
        #expect(await tab.firstRow() == row)
        await tab.close()
    }

    @Test("A bar that covers the top of a view changes nothing about that", arguments: [Container.vStack, .list, .table], [1500, 100_000])
    func bar(container: Container, distance: Int32) async throws {
        let page = container.page(rows: (0..<200).map { "Row \($0)" })
            .replacing(/^<(\w+)>/) { "<\($0.1) style='safeAreaPadding(.top, 50)'>" }
        let tab = try await EngineTab(page)
        await tab.scroll(by: distance)
        let row = await tab.firstRow()
        let position = try #require(tab.scrollView?.contentView.bounds.minY)
        await tab.openHelp()
        try await tab.lose(.views)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { abs((tab.scrollView?.contentView.bounds.minY ?? 0) - position) < 30 })
        await tab.settle()
        #expect(await tab.firstRow() == row)
        if container == .vStack { #expect(tab.scrollView?.contentView.bounds.minY == position) }
        await tab.close()
    }

    @Test("A page that an attribute has scrolled stays where the user has left it", arguments: Loss.allCases)
    func attribute(loss: Loss) async throws {
        let rows = (0..<200).map { "<Text id='row-\($0)' style='frame(height: 40)'>Row \($0)</Text>" }.joined()
        let tab = try await EngineTab("<ScrollView scrollPosition='row-20'><VStack>\(rows)</VStack></ScrollView>")
        #expect(await waitUntil { (tab.scrollView?.contentView.bounds.minY ?? 0) > 500 })
        await tab.scroll(by: 1500)
        let position = tab.scrollView?.contentView.bounds.minY
        await tab.openHelp()
        try await tab.lose(loss)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { tab.scrollView?.contentView.bounds.minY == position })
        await tab.settle()
        #expect(tab.scrollView?.contentView.bounds.minY == position)
        await tab.close()
    }

    @Test("After a reload, every scroll view is where it was", arguments: Container.allCases)
    func reload(container: Container) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        let scrollView = try #require(tab.scrollView)
        await tab.scroll(by: 1500)
        _ = await tab.firstRow()
        let position = scrollView.contentView.bounds.minY
        let root = tab.session.store.root
        tab.session.reload()
        #expect(await waitUntil { tab.session.store.root !== root && !tab.isFrozen })
        await tab.settle()
        #expect(tab.scrollView === scrollView)
        #expect(scrollView.contentView.bounds.minY == position)
        await tab.close()
    }

    @Test("A list that is still empty is no mistake, and goes back to its row when that comes", arguments: [Container.list, .form, .table])
    func emptyAtFirst(container: Container) async throws {
        let rows = (0..<200).map { "Row \($0)" }
        let tab = try await EngineTab(container.page(rows: rows))
        await tab.scroll(by: 1500)
        let row = await tab.firstRow()

        // The next page has no rows yet, and nothing of the old one is left.
        tab.host.registerRoute("/home", vml: EngineTab.stack(container.page(rows: [])))
        tab.session.navigation.maxCoveredPages = 0
        let root = tab.session.store.root
        tab.session.reload()
        #expect(await waitUntil { tab.session.store.root !== root && !tab.isFrozen })
        await tab.settle()
        try await tab.add(container.page(rows: rows), to: container)
        #expect(await waitUntil { (tab.scrollView?.contentView.bounds.minY ?? 0) > 1000 })
        #expect(await tab.firstRow() == row)
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("Once the user scrolls, the engine leaves the page alone", arguments: [Container.list, .form, .table, .lazyVStack])
    func userScrollsFirst(container: Container) async throws {
        try await expectNoJump(in: container, from: 1500, page: { container.page(rows: $0.map { "Row \($0)" }) }, after: { tab in
            await tab.scroll(by: -100)
            await tab.scroll(by: 60)
        })
    }

    @Test("The same with the End key, in a list whose rows have different heights", arguments: [Container.list, .table])
    func userPressesEndFirst(container: Container) async throws {
        try await expectNoJump(in: container, from: 4000, page: container.unevenPage, after: { tab in
            let scrollView = try #require(tab.scrollView)
            await tab.focus(scrollView)
            tab.press(.end, kVK_End)
            let hasMoved = await waitUntil { scrollView.contentView.bounds.minY > 0 }
            #expect(hasMoved)
            await tab.settle()
        })
    }

    /// The user loads the page again, and does something before the row comes where they were.
    private func expectNoJump(
        in container: Container, from distance: Int32, page: (Range<Int>) -> String, after action: (EngineTab) async throws -> Void
    ) async throws {
        let tab = try await EngineTab(page(0..<200))
        await tab.scroll(by: distance)
        _ = await tab.firstRow()
        tab.host.registerRoute("/home", vml: EngineTab.stack(page(0..<30)))
        tab.session.navigation.maxCoveredPages = 0
        let root = tab.session.store.root
        tab.session.reload()
        #expect(await waitUntil { tab.session.store.root !== root && !tab.isFrozen })
        await tab.settle()
        try await action(tab)
        let position = try #require(tab.scrollView?.contentView.bounds.minY)
        try await tab.add(page(30..<200), to: container)
        await tab.settle()
        // A command would have come with the new rows, or right after the client has told their height.
        let updates = tab.host.layoutUpdateCount
        tab.session.notifyLayoutUpdated()
        #expect(await waitUntil { tab.host.layoutUpdateCount > updates })
        await tab.settle()
        // The last half point of a scroll with a key can come much later than the rest.
        let distance = abs((tab.scrollView?.contentView.bounds.minY ?? 0) - position)
        #expect(distance <= 0.5)
        await tab.close()
    }

    /// The page never answers here, so its attribute keeps the first value.
    @Test("What the page has heard of an attribute still counts, unless the engine had to build the page again", arguments: [
        Loss.nothing, .viewsAndPageOfEngine,
    ])
    func toldValues(loss: Loss) async throws {
        let tab = try await EngineTab("<VStack id='box' open='false'><TextField /></VStack>")
        let heard = Mutex<[String]>([])
        tab.host.onInput { _, _, event in
            if case .customEvent(_, "change", let detail?, _) = event { heard.withLock { $0.append(detail) } }
        }
        func setOpen(_ isOpen: Bool) throws {
            let open = NodeAttributeReference<Bool>(attributeName: "open")
            open.changeBinding(node: try #require(tab.node("box")), session: tab.session).wrappedValue = isOpen
        }
        try setOpen(true)
        #expect(await waitUntil { heard.withLock(\.count) == 1 })
        await tab.openHelp()
        try await tab.lose(loss)
        tab.session.goBack()
        #expect(await tab.isBack())

        try setOpen(false)
        try setOpen(true)
        let expected = loss == .nothing ? [true, false, true] : [true, true]
        #expect(await waitUntil { heard.withLock(\.count) >= expected.count })
        #expect(heard.withLock(\.self) == expected.map { #"{"attribute":"open","value":\#($0)}"# })
        await tab.close()
    }

    @Test("Closed tabs and the pages that they have covered are gone")
    func closedTabs() async throws {
        weak var geometry: GeometrySnapshot?
        weak var root: FyreNode?
        weak var covered: FyreNode?
        for _ in 0..<3 {
            let tab = try await EngineTab(Container.list.page(rows: (0..<50).map { "Row \($0)" }))
            await tab.session.measure()
            let elements = tab.session.geometry.trackedNodeCount
            #expect(elements > 10)
            covered = tab.session.store.root
            await tab.openHelp()
            await tab.session.measure()
            // Nothing of the covered page is left here.
            #expect(tab.session.geometry.trackedNodeCount < 10)
            tab.session.goBack()
            #expect(await tab.isBack())
            await tab.session.measure()
            #expect(tab.session.geometry.trackedNodeCount == elements)
            await tab.openHelp()
            geometry = tab.session.geometry
            root = tab.session.store.root
            await tab.close()
        }
        #expect(await waitUntil { geometry == nil && root == nil && covered == nil })
    }
}

/// Who moves a scroll view, and which row is the first one after that.
@MainActor
@Suite("Reports of scroll views", .oneAtATime)
struct ScrollReportTests {
    typealias Container = KeptPageTests.Container

    enum Mover: CaseIterable {
        case wheel, trackpad, scrollBar, keyboard, assistiveTechnology, page, pageWithAnimation, newRows, largerWindow

        static let users: [Self] = [.wheel, .trackpad, .scrollBar, .keyboard, .assistiveTechnology]
        var isUser: Bool { Self.users.contains(self) }
    }

    @Test("The engine hears whether the user scrolls", arguments: Container.allCases, Mover.allCases)
    func mover(container: Container, mover: Mover) async throws {
        try await expectReports(of: mover, in: container, page: container.page(rows: (0..<200).map { "Row \($0)" }))
    }

    @Test("The same where the rows have different heights, if it is not the user", arguments: [
        Container.lazyVStack, .list, .table,
    ], Mover.allCases.filter { !$0.isUser })
    func pageInUnevenRows(container: Container, mover: Mover) async throws {
        try await expectReports(of: mover, in: container, page: container.unevenPage(0..<200))
    }

    /// On a Mac, a list learns these heights on the way, so it gets longer or shorter in the same step.
    @Test("The same where the rows have different heights, if it is the user", arguments: [Container.lazyVStack, .list, .table])
    func userInUnevenRows(container: Container) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<200))
        let scrollView = try #require(tab.scrollView)
        let node = try #require(tab.scrollNode)
        func position() -> CGFloat { scrollView.contentView.bounds.minY }
        let reports = ScrollReports(to: tab.session.geometry)
        for _ in 0..<12 {
            await tab.scroll(by: 300)
            // The next step is the first one after a rest.
            _ = await tab.firstRow()
        }
        if container != .lazyVStack {
            await tab.focus(scrollView)
            // On macOS 27, a list of SwiftUI does nothing with Page Up and Page Down.
            for (key, code) in [(KeyEquivalent.end, kVK_End), (.pageUp, kVK_PageUp), (.home, kVK_Home), (.pageDown, kVK_PageDown)] {
                let start = position()
                tab.press(key, code)
                if [.end, .home].contains(key) { #expect(await waitUntil { position() != start }) }
                await tab.settle()
            }
        }
        var steps: [Bool] = []
        var last = 0.0
        // A report can also only say that the content has got longer.
        for case .position(node.id, let y, let isFromUser) in reports.all where y != last {
            steps.append(isFromUser)
            last = y
        }
        #expect(steps.count >= 12 && !steps.contains(false), "\(reports.all)")
        await tab.close()
    }

    /// AppKit keeps the rows on the screen where they are, so it moves the table. A list only does that for a row that it has laid out.
    ///
    /// AppKit also throws the view of the row away at some time. Then nothing moves until the row comes back, and there is nothing to check. A
    /// `Table` of SwiftUI does the same (#370).
    @Test("When a row above the screen gets higher, nobody has scrolled", arguments: [Container.table])
    func higherRow(container: Container) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<200))
        let scrollView = try #require(tab.scrollView)
        tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: 100)])
        #expect(await waitUntil { scrollView.contentView.bounds.minY > 0 })
        await tab.rest()
        let table = try #require(scrollView.documentView as? NSTableView)
        try await expectOnlyMovement(in: tab, canStay: table.rowView(atRow: 98, makeIfNecessary: false) == nil) {
            // The header hides a part of row 99.
            let text = try #require(tab.rows[98].children.first)
            let style = "frame(height: 300)"
            tab.host.emitOps(tabID: tab.session.id, ops: [.setAttribute(nodeID: text.id, name: "style", value: style)])
        }
    }

    /// SwiftUI does the same in a lazy stack, unless many rows come at once.
    @Test("When rows come above the screen, nobody has scrolled", arguments: [Container.lazyVStack, .list, .table])
    func rowsAbove(container: Container) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<200))
        await tab.scroll(by: 2_000)
        await tab.rest()
        try await expectOnlyMovement(in: tab) {
            try await tab.add(container.unevenPage(200..<203), to: container, isAbove: true)
        }
    }

    /// A list can load more when the user is near its end.
    @Test("When rows come below while the user drags the scroll bar, it is still the user", arguments: [Container.lazyVStack, .list, .table])
    func rowsBelowDuringDrag(container: Container) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<100))
        let scrollView = try #require(tab.scrollView)
        // The scroll bar of a trackpad is only there while somebody scrolls.
        scrollView.scrollerStyle = .legacy
        await tab.rest()
        let reports = ScrollReports(to: tab.session.geometry)
        try await tab.dragScrollBar(of: scrollView) {
            let height = scrollView.documentView?.frame.height
            try await tab.add(container.unevenPage(100..<200), to: container)
            #expect(await waitUntil { scrollView.documentView?.frame.height != height })
        }
        let steps = steps(in: reports)
        #expect(steps.count >= 2 && !steps.contains(false), "\(reports.all)")
        await tab.close()
    }

    /// The client takes a list for at rest a moment after its last step, and forgets who that was.
    @Test("When the user goes on just as a list comes to rest, it is still the user", arguments: [Container.list, .table])
    func stepAtRest(container: Container) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<200))
        let scrollView = try #require(tab.scrollView)
        // The scroll bar of a trackpad is only there while somebody scrolls.
        scrollView.scrollerStyle = .legacy
        await tab.rest()
        let reports = ScrollReports(to: tab.session.geometry)
        let time = StoppedTime()
        tab.session.sleep = time.wait
        var observer: (any NSObjectProtocol)?
        try await tab.dragScrollBar(of: scrollView) {
            #expect(await waitUntil { !reports.all.isEmpty })
            // AppKit says this right after a step, and SwiftUI sees the step only after that.
            observer = NotificationCenter.default.addObserver(
                forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: nil
            ) { _ in MainActor.assumeIsolated { time.goOn() } }
        }
        #expect(await waitUntil { steps(in: reports).count >= 2 })
        #expect(!steps(in: reports).contains(false), "\(reports.all)")
        observer.map(NotificationCenter.default.removeObserver)
        time.goOn()
        await tab.close()
    }

    /// The animation of a key ends with steps of half a point, and each one takes longer than the one before. So the list is already at rest
    /// when the last one comes, and it can get longer in the same moment, because it learns how high its last rows are.
    @Test("The last half point of a scroll counts for whoever has scrolled", arguments: [Container.list, .table], [true, false])
    func lastHalfPoint(container: Container, isUser: Bool) async throws {
        let tab = try await EngineTab(container.unevenPage(0..<200))
        let scrollView = try #require(tab.scrollView)
        let (clip, content) = (scrollView.contentView, try #require(scrollView.documentView))
        if isUser {
            await tab.scroll(by: 300)
        } else {
            tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: 100)])
            #expect(await waitUntil { clip.bounds.minY > 0 })
        }
        await tab.rest()

        let reports = ScrollReports(to: tab.session.geometry)
        let end = NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 0.5)
        content.postsFrameChangedNotifications = true
        let observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: content, queue: nil
        ) { _ in MainActor.assumeIsolated { clip.scroll(to: end) } }
        try await tab.add(container.unevenPage(200..<203), to: container)
        #expect(await waitUntil { !steps(in: reports).isEmpty })
        NotificationCenter.default.removeObserver(observer)
        #expect(Set(steps(in: reports)) == [isUser], "\(reports.all)")
        await tab.close()
    }

    /// For each step, whether it was the user. A report can also only say that the content has got longer.
    private func steps(in reports: ScrollReports) -> [Bool] {
        var steps: [Bool] = []
        var last = 0.0
        for case .position(_, let y, let isFromUser) in reports.all where y != last {
            steps.append(isFromUser)
            last = y
        }
        return steps
    }

    /// The view moves after `change`, unless it `canStay` where it is, and nothing says that it was the user.
    private func expectOnlyMovement(
        in tab: EngineTab, canStay: @autoclosure () -> Bool = false, after change: () async throws -> Void
    ) async throws {
        let scrollView = try #require(tab.scrollView)
        let start = scrollView.contentView.bounds.minY
        let reports = ScrollReports(to: tab.session.geometry)
        try await change()
        #expect(await waitUntil { scrollView.contentView.bounds.minY != start && !reports.all.isEmpty || canStay() })
        await tab.settle()
        #expect(reports.all.allSatisfy { if case .position(_, _, true) = $0 { false } else { true } }, "\(reports.all)")
        await tab.close()
    }

    private func expectReports(of mover: Mover, in container: Container, page: String) async throws {
        let tab = try await EngineTab(page)
        let scrollView = try #require(tab.scrollView)
        // The scroll bar of a trackpad is only there while somebody scrolls.
        if mover == .scrollBar { scrollView.scrollerStyle = .legacy }
        if mover.isUser {
            await tab.scroll(by: 200)
        } else {
            // A scroll of the user goes on for a moment. At its end, a view moves when it gets larger.
            tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: mover == .largerWindow ? 199 : 50)])
            #expect(await waitUntil { scrollView.contentView.bounds.minY > 0 })
        }
        _ = await tab.firstRow()
        await tab.settle()
        let start = scrollView.contentView.bounds.minY
        let node = try #require(tab.scrollNode)
        let reports = ScrollReports(to: tab.session.geometry)
        let updates = tab.host.layoutUpdateCount
        // However long the page takes to scroll on a busy machine, nobody takes that for the user.
        let time = StoppedTime()
        if !mover.isUser { tab.session.sleep = time.wait }

        switch mover {
        case .wheel, .trackpad, .scrollBar, .keyboard, .assistiveTechnology: await tab.userScrolls(scrollView, with: mover)
        case .page: tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: 100)])
        case .pageWithAnimation: tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: 100, animated: true)])
        case .newRows: try await tab.add(container.page(rows: ["New"]), to: container)
        case .largerWindow: tab.window.window.setContentSize(CGSize(width: 320, height: 600))
        }

        #expect(await waitUntil { !reports.all.isEmpty })
        await tab.settle()
        let users = reports.all.compactMap { report in
            if case .position(node.id, _, let isFromUser) = report { isFromUser } else { nil }
        }
        #expect(Set(users) == [mover.isUser], "\(reports.all)")
        #expect((scrollView.contentView.bounds.minY == start) == (mover == .newRows))
        #expect(await waitUntil { tab.host.layoutUpdateCount > updates })
        time.goOn()
        await tab.close()
    }

    @Test("When the user scrolls right after a command, the view does not jump back", arguments: Container.allCases, Mover.users)
    func userScrollsAfterCommand(container: Container, mover: Mover) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        // SwiftUI cannot scroll a list or a table to a position on a Mac.
        let hasPositions = ![.list, .table].contains(container)
        let node = try #require(tab.scrollNode)
        let commands = [tab.command(toRow: 100)] + (hasPositions ? [.scrollTo(nodeID: node.id, x: 0, y: 1_500)] : [])
        for command in commands {
            let scrollView = try #require(tab.scrollView)
            // The scroll bar of a trackpad is only there while somebody scrolls.
            if mover == .scrollBar { scrollView.scrollerStyle = .legacy }
            await tab.settle()
            func position() -> CGFloat { scrollView.contentView.bounds.minY }
            var start: CGFloat?
            let user = NextMove(of: scrollView) {
                start = position()
                await tab.userScrolls(scrollView, with: mover)
            }
            tab.host.emitOps(tabID: tab.session.id, ops: [command])
            #expect(await waitUntil { start.map { abs(position() - $0) > 100 } == true })
            await tab.settle()
            #expect(start.map { abs(position() - $0) > 100 } == true)
            user.stop()
        }
        await tab.close()
    }

    /// The last command is also one for a row where the view already is.
    @Test("When the user scrolls long after a command, the view does not jump back", arguments: Container.allCases, [
        ([100], false), ([100, 100], false), ([100, 100], true), ([0], false), ([0], true),
    ] as [(rows: [Int], animated: Bool)])
    func userScrollsLater(container: Container, commands: (rows: [Int], animated: Bool)) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        let scrollView = try #require(tab.scrollView)
        for row in commands.rows {
            let last = tab.session.lastScrollCommandID
            tab.host.emitOps(tabID: tab.session.id, ops: [tab.command(toRow: row, animated: commands.animated)])
            #expect(await waitUntil { tab.session.lastScrollCommandID != last && tab.session.scrollCommands.isEmpty })
            #expect(await waitUntil { row == 0 || scrollView.contentView.bounds.minY > 0 })
            await tab.settle()
        }
        let start = scrollView.contentView.bounds.minY
        await tab.scroll(by: 300)
        #expect(await waitUntil { scrollView.contentView.bounds.minY == start + 300 })
        await tab.settle()
        #expect(scrollView.contentView.bounds.minY == start + 300)
        await tab.close()
    }

    @Test("The first row comes once, when a list has come to rest", arguments: [Container.list, .form, .table])
    func firstRow(container: Container) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<200).map { "Row \($0)" }))
        let reports = ScrollReports(to: tab.session.geometry)
        func rows() -> [FyreNodeID?] {
            reports.all.compactMap { if case .firstRow(_, let row) = $0 { .some(row) } else { nil } }
        }
        let time = StoppedTime()
        tab.session.sleep = time.wait
        for step in 1...20 {
            await tab.scroll(by: 37)
            #expect(await waitUntil { reports.all.count >= step })
        }
        #expect(rows().isEmpty)
        time.goOn()
        #expect(await waitUntil { !rows().isEmpty })
        await tab.settle()
        #expect(try rows() == [#require(tab.scrollNode?.firstRowOnScreen).id])

        // At the start there can be something above the first row, so the position says it all.
        await tab.scroll(by: -10_000)
        await tab.scroll(by: 500)
        #expect(await waitUntil { rows().count == 2 })
        await tab.settle()
        #expect(rows().count == 2)
        await tab.close()
    }

    @Test("The engine hears of a longer page without a scroll", arguments: Container.allCases)
    func longerPage(container: Container) async throws {
        let tab = try await EngineTab(container.page(rows: (0..<50).map { "Row \($0)" }))
        let node = try #require(tab.scrollNode)
        func height() -> Double { tab.session.geometry.scrollPosition(for: node.id)?.contentHeight ?? 0 }
        #expect(await waitUntil { height() > 0 })
        await tab.settle()
        let before = height()
        let updates = tab.host.layoutUpdateCount
        try await tab.add(container.page(rows: (50..<60).map { "Row \($0)" }), to: container)
        #expect(await waitUntil { height() > before })
        #expect(await waitUntil { tab.host.layoutUpdateCount > updates })
        await tab.close()
    }
}

/// Time that stands still until ``goOn()``. What has waited for it goes on in the next turn.
@MainActor
final class StoppedTime {
    private var isStopped = true
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait(for duration: Duration) async {
        guard isStopped else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func goOn() {
        isStopped = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// Lets the user do something as soon as a scroll view has moved.
@MainActor
private final class NextMove: NSObject {
    private var action: (@MainActor () async -> Void)?

    init(of scrollView: NSScrollView, action: @escaping @MainActor () async -> Void) {
        self.action = action
        super.init()
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(move), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
    }

    func stop() { action = nil }

    @objc private func move() {
        guard let action else { return }
        stop()
        Task {
            // In the first turn after a scroll, SwiftUI can go back there once more by itself, also in an app without pages.
            await Task.yield()
            await action()
        }
    }
}

/// A tab in a window, and the engine that keeps its pages. The first page is "/home".
@MainActor
final class EngineTab {
    nonisolated static let home = URL(string: "https://app.example/home")!
    nonisolated static let help = URL(string: "https://app.example/help")!
    nonisolated static let moreHelp = URL(string: "https://app.example/more-help")!

    private(set) var host = LocalVMLMockHost()
    private(set) var engine: FyreEngine
    private(set) var session: FyreTabSession
    private(set) var window: HostedWindow<FyreView>
    /// What the server has at each path.
    private let pages: [String: String]
    /// How many times the client waits for something now.
    private var waits = 0

    static func stack(_ children: String) -> String { "<NavigationStack>\(children)</NavigationStack>" }

    convenience init(_ children: String) async throws {
        let help = Self.stack("<Text>Help</Text>")
        try await self.init(pages: ["/home": Self.stack(children), Self.help.path: help, Self.moreHelp.path: help])
    }

    init(pages: [String: String]) async throws {
        self.pages = pages
        (engine, session, window) = try await Self.launch(host, pages)
        await watch()
    }

    private static func launch(
        _ host: LocalVMLMockHost, _ pages: [String: String], saved: Data? = nil
    ) async throws -> (FyreEngine, FyreTabSession, HostedWindow<FyreView>) {
        for (path, vml) in pages { host.registerRoute(path, vml: vml) }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: home)
        FyreSessionStateRestorer().restoreIfNeeded(into: session, from: saved, defaultURL: home)
        return (engine, session, HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400)))
    }

    /// The system ends the app and starts it again. Only the server is the same, and what the window has saved.
    func restart(from saved: Data? = nil) async throws {
        let saved = try #require(saved ?? FyreSessionStateRestorer().captureEncodedData(from: session))
        await close()
        host = LocalVMLMockHost()
        (engine, session, window) = try await Self.launch(host, pages, saved: saved)
        await watch()
    }

    private func watch() async {
        let wait = session.sleep
        session.sleep = { [weak self] in
            self?.waits += 1
            await wait($0)
            self?.waits -= 1
        }
        #expect(await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    // MARK: Pages

    var isFrozen: Bool { session.page(for: session.navigation.topEntry).isFrozen }

    func openHelp(at address: URL = EngineTab.help) async {
        let count = session.navigation.path.count
        session.navigate(to: address, presentationHint: .push)
        #expect(await waitUntil { self.session.navigation.path.count == count + 1 && !self.isFrozen })
        #expect(await waitUntil { self.scrollView == nil && self.field == nil })
        await settle()
    }

    func lose(_ loss: ReturnToPageTests.Loss) async throws {
        switch loss {
        case .nothing: return
        case .views: session.navigation.dropCoveredPages()
        case .viewsAndPageOfEngine:
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
        case .app: try await restart()
        }
        await settle()
    }

    func isBack() async -> Bool {
        let isBack = await waitUntil {
            self.window.layout()
            return self.session.navigation.path.isEmpty && !self.isFrozen && (self.scrollView != nil || self.field != nil)
        }
        await settle()
        return isBack
    }

    /// Adds the rows of another page to the container of this one, as a script would.
    func add(_ page: String, to container: KeptPageTests.Container, isAbove: Bool = false) async throws {
        var nextID = try #require(host.allocateNodeIDs(count: 2_000, in: session.id))
        let copy = FyreNode(subtree: try LocalVMLParser.parse(page, manifest: .standard, startingNodeID: &nextID))
        let parent = try #require(rowParent)
        let new = Self.rowParent(in: copy)?.children.filter { $0.tagName != "TableColumn" } ?? []
        var previous = parent.children.last { !isAbove || $0.tagName == "TableColumn" }?.id
        var ops: [RenderOp] = []
        for row in new {
            ops.append(.insertSubtree(parentID: parent.id, previousSiblingID: previous, node: Self.subtree(row)))
            previous = row.id
        }
        host.emitOps(tabID: session.id, ops: ops)
        let last = previous
        #expect(await waitUntil { last.flatMap(self.session.store.node(for:)) != nil })
        await settle()
    }

    private static func subtree(_ node: FyreNode) -> FyreSubtreeNode {
        FyreSubtreeNode(
            id: node.id, kind: node.kind, tagName: node.tagName, textValue: node.textValue, attributes: node.attributes,
            children: node.children.map(subtree)
        )
    }

    // MARK: Elements

    func node(_ id: String) -> FyreNode? { session.store.root?.descendant(withID: id) }

    var scrollNode: FyreNode? { session.store.root?.outermostScrollContainers.first }

    private var rowParent: FyreNode? { session.store.root.flatMap(Self.rowParent) }

    /// The element with the rows. Around those of a stack is a scroll view.
    private static func rowParent(in root: FyreNode) -> FyreNode? {
        guard let container = root.outermostScrollContainers.first else { return nil }
        return container.tagName == "ScrollView" ? container.children.first : container
    }

    var rows: [FyreNode] { rowParent?.children.filter { $0.tagName != "TableColumn" } ?? [] }

    func command(toRow index: Int, animated: Bool = false) -> RenderOp {
        .scrollIntoView(nodeID: rows[index].id, anchor: .top, animated: animated)
    }

    /// The text of the first row on the screen, once the view has come to rest.
    func firstRow() async -> String? {
        guard let node = scrollNode else { return nil }
        if node.tagName != "ScrollView" { #expect(await waitUntil { node.firstRow != nil }) }
        await session.measure()
        let row = node.tagName == "ScrollView" ? node.children.first?.firstRowOfStack(below: node) : node.firstRowOnScreen
        return row?.textContent
    }

    var textOfEngine: String? {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if case .text(let text, _, _) = node.controlState { return text }
            nodes += node.children
        }
        return nil
    }

    // MARK: Views

    var field: NSTextField? { all(NSTextField.self).first(where: \.isEditable) }
    /// A text editor, or what a field uses while it has the focus.
    var textView: NSTextView? { all(NSTextView.self).first }
    var scrollView: NSScrollView? { all(NSScrollView.self).first }

    private func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }

    /// Types at the end of the field, which gets the focus if it does not have it.
    func type(_ text: String) async throws {
        let field = try #require(field)
        if field.currentEditor() == nil { window.window.makeFirstResponder(field) }
        let id = node("field")?.id
        // A key that comes earlier can get lost.
        #expect(await waitUntil { self.session.pendingFocusNodeID == id })
        let end = field.stringValue.utf16.count
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        let expected = field.stringValue + text
        for letter in text { window.press(KeyEquivalent(letter)) }
        #expect(field.stringValue == expected)
        #expect(await waitUntil { self.textOfEngine == expected })
    }

    func scroll(by distance: Int32) async {
        guard let scrollView else { return }
        await window.scroll(scrollView, by: distance)
        await settle()
    }

    /// Gives a list the keyboard, as a click into it does.
    func focus(_ scrollView: NSScrollView) async {
        window.window.makeFirstResponder(scrollView.documentView)
        await settle()
    }

    /// Presses a key as the user does. The page hears it before the list uses it.
    func press(_ key: KeyEquivalent, _ keyCode: Int) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.send(type, typing: String(key.character), keyCode: keyCode, modifiers: .function)
        }
    }

    /// Scrolls as the user does.
    func userScrolls(_ scrollView: NSScrollView, with mover: ScrollReportTests.Mover) async {
        switch mover {
        case .wheel: await window.scroll(scrollView, by: 300)
        case .trackpad: await window.scroll(scrollView, by: 300, isTouching: true)
        case .scrollBar: dragScrollBar(of: scrollView)
        case .keyboard: pressEnd(in: scrollView)
        case .assistiveTechnology:
            scrollView.perform(NSSelectorFromString("accessibilityPerformAction:"), with: "AXScrollDownByPage")
        case .page, .pageWithAnimation, .newRows, .largerWindow: break
        }
    }

    private func dragScrollBar(of scrollView: NSScrollView) {
        guard let scroller = scrollView.verticalScroller else { return }
        let knob = scroller.rect(for: .knob)
        drag(in: scroller, from: NSPoint(x: knob.midX, y: knob.midY), by: 40)
    }

    /// Drags the scroll bar in two steps. The mouse stays down between them, while the page changes.
    func dragScrollBar(of scrollView: NSScrollView, during change: @escaping () async throws -> Void) async throws {
        let scroller = try #require(scrollView.verticalScroller)
        let knob = scroller.rect(for: .knob)
        func event(_ type: NSEvent.EventType, by distance: CGFloat) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: scroller.convert(NSPoint(x: knob.midX, y: knob.midY + distance), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        func post(_ type: NSEvent.EventType, by distance: CGFloat) {
            event(type, by: distance).map { NSApplication.shared.postEvent($0, atStart: false) }
        }
        let steps = Task {
            defer { post(.leftMouseUp, by: 80) }
            for distance: CGFloat in [40, 80] {
                let start = scrollView.contentView.bounds.minY
                post(.leftMouseDragged, by: distance)
                #expect(await waitUntil { scrollView.contentView.bounds.minY != start })
                if distance == 40 { try await change() }
            }
        }
        // The scroll bar waits for the next events itself. Tasks only go on meanwhile if it does not wait inside of one.
        _ = await react(to: { true }, with: { event(.leftMouseDown, by: 0).map(self.window.window.sendEvent) })
        try await steps.value
    }

    /// The text begins 6 points from the edge. A click on the edge itself selects all of it.
    func click(_ field: NSTextField, x: CGFloat) {
        drag(in: field, from: NSPoint(x: x, y: field.bounds.midY), by: 0)
    }

    /// The field that the user types into now.
    var fieldWithKeyboard: NSTextField? { (window.window.firstResponder as? NSTextView)?.delegate as? NSTextField }

    /// Clicks with the second button in a corner of the window, where nothing is. The app sees that before the window does.
    func clickNothing() {
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 2, y: 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        )
        event.map(NSApplication.shared.sendEvent)
    }

    /// Whether the control that has the focus gets its cursor there, and nothing moves it afterwards.
    func keepsCursor(at position: Int) async -> Bool {
        func isThere() -> Bool {
            window.window.firstResponder === textView && textView?.selectedRange() == NSRange(location: position, length: 0)
        }
        guard await waitUntil(condition: isThere) else { return false }
        return await staysTrue(isThere)
    }

    /// Whether this control gets the keyboard, and nothing takes it away afterwards.
    func keepsKeyboard(in control: NSView?) async -> Bool {
        func hasIt() -> Bool {
            window.layout()
            return control != nil && (window.window.firstResponder === control || fieldWithKeyboard === control)
        }
        guard await waitUntil(condition: hasIt) else { return false }
        return await staysTrue(hasIt)
    }

    private func drag(in view: NSView, from start: NSPoint, by distance: CGFloat) {
        let points = [start.y, start.y + distance].map { view.convert(NSPoint(x: start.x, y: $0), to: nil) }
        window.drag(from: points[0], along: [points[1]])
    }

    /// Sends what the End key does to the view that would get it.
    private func pressEnd(in scrollView: NSScrollView) {
        if let table = scrollView.documentView as? NSTableView {
            window.window.makeFirstResponder(table)
            table.scrollToEndOfDocument(nil)
        } else {
            scrollView.pageDown(nil)
        }
    }

    /// Waits until nothing moves any more.
    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return [all(NSScrollView.self).map(\.contentView.bounds)]
        }
    }

    /// Waits until the client also takes the scroll views for at rest.
    func rest() async {
        await settle()
        #expect(await waitUntil { self.waits == 0 })
    }
}

private extension KeptPageTests.Container {
    /// A page whose rows have different heights.
    func unevenPage(_ rows: Range<Int>) -> String {
        page(rows: rows.map { "Row \($0)" }).replacing(/<Text>Row (\d+)/) { row in
            "<Text style='frame(height: \([20, 90, 35, 140, 60][(Int(row.1) ?? 0) % 5]))'>Row \(row.1)"
        }
    }
}

private extension FyreNode {
    /// The first child that is not above the start of `scrollView`.
    func firstRowOfStack(below scrollView: FyreNode) -> FyreNode? {
        guard let top = scrollView.lastReportedFrame.map({ $0.y + scrollView.topInset }) else { return nil }
        return children.first { child in
            guard child.lastReportedIsRendered, let frame = child.lastReportedFrame else { return false }
            return frame.y + frame.height > top + 1
        }
    }
}
#endif
