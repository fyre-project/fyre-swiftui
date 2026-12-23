#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// A page that another one covers stays as it is, until the user comes back to it.
@MainActor
@Suite("Kept pages", .oneAtATime)
struct KeptPageTests {
    enum Container: String, CaseIterable {
        case vStack, lazyVStack, list, table, form

        /// Nothing in it has an `id`.
        func page(rows: [String]) -> String {
            switch self {
            case .vStack: "<ScrollView><VStack>\(texts(rows))</VStack></ScrollView>"
            case .lazyVStack: "<ScrollView><LazyVStack>\(texts(rows))</LazyVStack></ScrollView>"
            case .list: "<List>\(texts(rows))</List>"
            case .table: """
                <Table><TableColumn title="Name" />\(rows.map { "<TableRow><Text>\($0)</Text></TableRow>" }.joined())</Table>
                """
            case .form: #"<Form style="formStyle(.grouped)">\#(texts(rows))</Form>"#
            }
        }

        private func texts(_ rows: [String]) -> String {
            rows.map { "<Text>\($0)</Text>" }.joined()
        }
    }

    enum Change: CaseIterable {
        case none, rowInFront, rowAtTheEnd, bannerInFront

        func page(_ container: Container) -> String {
            let rows = (0..<300).map { "Row \($0)" }
            return switch self {
            case .none: container.page(rows: rows)
            case .rowInFront: container.page(rows: ["New"] + rows)
            case .rowAtTheEnd: container.page(rows: rows + ["New"])
            // Everything else is still the same element.
            case .bannerInFront: "<Text>New</Text>\(container.page(rows: rows))"
            }
        }
    }

    @Test("After a push and back, the page is where it was", arguments: Container.allCases, Change.allCases)
    func pushAndBack(container: Container, change: Change) async throws {
        for goesBackByHand in [false, true] {
            let tab = try await TestTab(.stack(Change.none.page(container)))
            let scrollView = try #require(tab.scrollViews.first)
            let jumps = tab.scroll(scrollView, to: 1500)

            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })

            if goesBackByHand {
                tab.session.navigation.path = []
                #expect(await waitUntil { tab.scrollViews.first === scrollView })
            }
            try tab.show(.stack(change.page(container)), key: "home", index: 0)
            #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
            #expect(await waitUntil { tab.scrollViews.first === scrollView })
            await tab.settle()
            #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
            #expect(jumps.positions.isEmpty)
            // The engine hears where the new nodes are.
            let node = try #require(tab.node(where: \.isScrollContainer))
            #expect(await waitUntil { tab.session.geometry.scrollPosition(for: node.id)?.offsetY == 1500 })
            await tab.close()
        }
    }

    @Test("A list of ten thousand rows is where it was")
    func longList() async throws {
        let rows = (0..<10_000).map { "Row \($0)" }
        let tab = try await TestTab(.stack(Container.list.page(rows: rows)))
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 60_000)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        try tab.show(.stack(Container.list.page(rows: rows + ["New"])), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        await tab.settle()
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A page that a script has pushed changes nothing on the page before", arguments: Container.allCases)
    func pushState(container: Container) async throws {
        let tab = try await TestTab(.stack(Change.none.page(container)))
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        let stack = try #require(tab.node { $0.tagName == "NavigationStack" })
        let content = try #require(stack.children.first)
        let row = try #require(tab.node { $0.textValue == "Row 100" })

        tab.event(.sameDocumentPush, key: "detail", index: 1)
        let detail = try tab.parse("<Text>Detail</Text>")
        tab.send([
            .removeNode(nodeID: content.id),
            .insertSubtree(parentID: stack.id, previousSiblingID: nil, node: detail),
        ])
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        #expect(row.textValue == "Row 100")

        // The page changes only later, because the script has to ask the server first.
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).isFrozen)
        tab.send([
            .removeNode(nodeID: detail.id),
            .insertSubtree(parentID: stack.id, previousSiblingID: nil, node: try tab.parse(Change.rowAtTheEnd.page(container))),
        ])
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)])
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("If the script changes nothing, the user can use the page after a second")
    func pushStateWithoutChange() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        var naps: [Duration] = []
        var (stream, continuation) = AsyncStream<Void>.makeStream()
        tab.session.sleep = { duration in
            naps.append(duration)
            for await _ in stream { break }
        }
        tab.event(.sameDocumentPush, key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") })
        tab.event(.sameDocumentTraverse, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && naps == [.seconds(1)] })
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).isFrozen)
        continuation.yield()
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        (stream, continuation) = AsyncStream<Void>.makeStream()
        await tab.close()
    }

    @Test("No modifier builds the page again when another one covers it", arguments: [
        "accessibilityLabel(\"Rows\")",
        "alert(\"Title\", isPresented: attr(open), actions: :actions)",
        "background(content: :actions)",
        "confirmationDialog(\"Title\", isPresented: attr(open), actions: :actions)",
        "contextMenu(menuItems: :actions)",
        "defaultFocus(attr(focus), \"a\")",
        "dialogSuppressionToggle(isSuppressed: attr(open))",
        "draggable(\"Text\")",
        "findNavigator(isPresented: attr(open))",
        "focused(attr(open))",
        "focused(attr(focus), equals: \"a\")",
        "gesture(TapGesture().onEnded(tapped))",
        "onAppear(perform: appeared).task(action: loaded)",
        "onHover(perform: hovered).onTapGesture(perform: tapped)",
        "popover(isPresented: attr(open), content: :actions)",
        "searchable(text: attr(query))",
        "sensoryFeedback(.success, trigger: open)",
        "sheet(isPresented: attr(open), content: :actions)",
    ])
    func modifiers(style: String) async throws {
        let rows = (0..<300).map { "<Text>Row \($0)</Text>" }.joined()
        let page = TestTab.Markup.stack("""
        <VStack style='\(style)'>
            <ScrollView><VStack>\(rows)</VStack></ScrollView><Text template="actions">Actions</Text>
        </VStack>
        """)
        let tab = try await TestTab(page)
        #expect(tab.session.debugDiagnostics.map(\.message).isEmpty)
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.scrollViews.isEmpty })
        try tab.show(page, key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && tab.scrollViews.first === scrollView })
        await tab.settle()
        #expect(tab.scrollViews.first === scrollView)
        #expect(jumps.positions.isEmpty)
        await tab.close()
    }

    @Test("A sheet changes nothing on the page behind it", arguments: [false, true])
    func sheet(hasStack: Bool) async throws {
        let content = "<VStack><TextField value=\"abc\" />\(Change.none.page(.vStack))</VStack>"
        let home = hasStack ? TestTab.Markup.stack(content) : .plain(content)
        let tab = try await TestTab(home)
        let scrollView = try #require(tab.scrollViews.first)
        let jumps = tab.scroll(scrollView, to: 1500)
        let editableField = tab.window.all(NSTextField.self).first(where: \.isEditable)
        let field = try #require(editableField)
        tab.window.window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
        await tab.settle()
        let page = try #require(tab.session.store.root)

        try tab.show(.plain("<Text>Sheet</Text>"), key: "sheet", index: 1, hint: .sheet)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        await tab.settle()
        func isUnchanged() -> Bool {
            tab.scrollViews.map(ObjectIdentifier.init) == [ObjectIdentifier(scrollView)] && jumps.positions.isEmpty
                && tab.window.all(NSTextField.self).contains(field)
                && field.currentEditor()?.selectedRange == NSRange(location: 1, length: 0)
        }
        #expect(isUnchanged())
        #expect(tab.session.page(for: tab.session.navigation.rootEntry).root === page)

        tab.session.navigation.activeSheet = nil
        #expect(await waitUntil { tab.window.window.sheets.isEmpty && !tab.host.recordedNavigations.isEmpty })
        #expect(isUnchanged())
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(isUnchanged())
        // The new page of the engine hears which of its fields has the keyboard.
        let node = try #require(tab.node { $0.tagName == "TextField" })
        #expect(tab.session.pendingFocusNodeID == node.id)
        await tab.close()
    }

    @Test("Nobody can use a page before the engine is there")
    func frozenPage() async throws {
        let home = TestTab.Markup.stack("<Button style='frame(width: 300, height: 300)'>Buy</Button>")
        let tab = try await TestTab(home)
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination })
        await tab.settle()
        let middle = CGRect(x: 0, y: 0, width: 320, height: 400)
        tab.window.click(content: middle)
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        await tab.settle()
        #expect(tab.taps.isEmpty)
        tab.window.click(content: middle)
        let button = try #require(tab.node { $0.tagName == "Button" })
        #expect(await waitUntil { !tab.taps.isEmpty })
        #expect(tab.taps == [button.id])
        await tab.close()
    }

    @Test("A page that comes back with new nodes hears again what is on the screen")
    func reports() async throws {
        let home = TestTab.Markup.stack("""
        <ScrollView style="onAppear(perform: appeared).task(action: loaded).onGeometryChange(for: .size, action: sized)">
            <Text style="onScrollVisibilityChange(threshold: 0.5, shown)">Home</Text>
        </ScrollView>
        """)
        let names = ["appeared", "loaded", "shown"]
        for goesBackByHand in [false, true] {
            let tab = try await TestTab(home)
            func events() -> [String] {
                let ids = [tab.node { $0.tagName == "ScrollView" }?.id, tab.node { $0.tagName == "Text" }?.id]
                return tab.host.recordedInputs.compactMap { input in
                    guard case .customEvent(let nodeID, let name, _, _) = input.event, ids.contains(nodeID) else { return nil }
                    return name
                }.sorted()
            }
            /// The size can really change while the page slides in.
            func eventsWithoutSize() -> [String] { events().filter { $0 != "sized" } }
            #expect(await waitUntil { eventsWithoutSize() == names && events().contains("sized") })
            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
            #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
            await tab.settle()
            if goesBackByHand {
                tab.session.navigation.path = []
                #expect(await waitUntil { !tab.session.hasMountedDestination })
            }
            try tab.show(home, key: "home", index: 0)
            #expect(await waitUntil {
                tab.isTopOfStack("home") && eventsWithoutSize() == names && events().contains("sized")
            })
            await tab.settle()
            #expect(eventsWithoutSize() == names, "By hand: \(goesBackByHand)")
            await tab.close()
        }
    }

    @Test("A password comes back from the engine, even if it has not answered yet", arguments: [false, true])
    func password(isPushedByScript: Bool) async throws {
        func home(_ text: String) -> TestTab.Markup { .stack("<VStack><SecureField value=\"\(text)\" /></VStack>") }
        let tab = try await TestTab(home(""))
        var field: NSSecureTextField? { tab.window.all(NSSecureTextField.self).first }
        tab.window.window.makeFirstResponder(field)
        for key in "secret" { tab.window.press(KeyEquivalent(key)) }
        #expect(await waitUntil { tab.texts.last == "secret" })
        let node = try #require(tab.node { $0.tagName == "SecureField" })

        if isPushedByScript {
            tab.event(.sameDocumentPush, key: "detail", index: 1)
        } else {
            try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        }
        #expect(await waitUntil { tab.isTopOfStack("detail") && tab.session.hasMountedDestination })
        #expect(node.typedText == "••••••")
        if isPushedByScript {
            tab.event(.sameDocumentTraverse, key: "home", index: 0)
            tab.send([.setAttribute(nodeID: node.id, name: "prompt", value: "Password")])
        } else {
            try tab.show(home("secret"), key: "home", index: 0)
        }
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        #expect(await waitUntil { !tab.session.page(for: tab.session.navigation.rootEntry).isFrozen })
        #expect(await waitUntil { field?.stringValue == "secret" })
        tab.window.window.makeFirstResponder(field)
        field?.currentEditor()?.selectedRange = NSRange(location: 6, length: 0)
        tab.window.press("s")
        #expect(await waitUntil { tab.texts.last == "secrets" })
        #expect(!tab.texts.contains { $0.contains("•") })
        await tab.close()
    }

    @Test("An old page is empty until the engine has sent it")
    func oldPage() async throws {
        let home = TestTab.Markup.stack(Change.none.page(.vStack))
        let tab = try await TestTab(home)
        tab.session.navigation.maxCoveredPages = 1
        for (index, key) in ["one", "two"].enumerated() {
            try tab.show(.stack("<Text>\(key)</Text>"), key: key, index: index + 1)
            #expect(await waitUntil { tab.isTopOfStack(key) })
        }
        #expect(tab.session.navigation.coveredPage(for: "home") == nil)
        #expect(tab.session.navigation.coveredPage(for: "one") != nil)
        await tab.settle()
        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination })
        await tab.settle()
        #expect(tab.scrollViews.isEmpty)
        try tab.show(home, key: "home", index: 0)
        #expect(await waitUntil { tab.scrollViews.count == 1 })
        await tab.close()
    }

    @Test("Addresses on a covered page are still relative to it")
    func addresses() async throws {
        let home = TestTab.Markup.stack("<Text>Home</Text>")
        let tab = try await TestTab(home)
        let node = try #require(tab.node { $0.tagName == "Text" })
        let url = tab.session.navigation.activeURL
        try tab.show(.stack("<Text>Detail</Text>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.isTopOfStack("detail") })
        let detail = try #require(tab.node { $0.tagName == "Text" })
        #expect(tab.session.navigation.pageURL(of: node) == url)
        #expect(tab.session.navigation.pageURL(of: detail)?.path == "/detail")
        // The page that slides away keeps its address, too.
        tab.session.navigation.path = []
        #expect(tab.session.navigation.pageURL(of: node) == url)
        #expect(tab.session.navigation.pageURL(of: detail)?.path == "/detail")
        await tab.close()
    }

    // MARK: - Failures

    @Test("When going back fails, the page is there again and can be used")
    func failedPop() async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.stack("<TextField prompt=\"Detail\" />"), key: "detail", index: 1)
        func field() -> NSTextField? { tab.window.all(NSTextField.self).first(where: \.isEditable) }
        #expect(await waitUntil { tab.isTopOfStack("detail") && field() != nil })
        await tab.settle()

        tab.session.navigation.path = []
        #expect(await waitUntil { !tab.session.hasMountedDestination && !tab.host.recordedNavigations.isEmpty })
        tab.fail()
        #expect(await waitUntil { tab.isTopOfStack("detail") && field()?.isEnabled == true })
        #expect(tab.session.lastNavigationError == "Offline")
        #expect(!tab.session.page(for: tab.session.navigation.topEntry).isFrozen)
        await tab.settle()
        tab.window.window.makeFirstResponder(field())
        tab.window.press("a")
        #expect(await waitUntil { tab.texts == ["a"] })

        // The next time it works.
        tab.session.navigation.path = []
        try tab.show(.stack("<Text>Home</Text>"), key: "home", index: 0)
        #expect(await waitUntil { tab.isTopOfStack("home") && !tab.session.hasMountedDestination })
        await tab.close()
    }

    @Test("When closing a sheet or a cover fails, it opens again", arguments: [FyrePresentationHint.sheet, .fullScreenCover], [false, true])
    func failedClose(hint: FyrePresentationHint, isImmediate: Bool) async throws {
        let tab = try await TestTab(.stack("<Text>Home</Text>"))
        try tab.show(.plain("<Text>Modal</Text>"), key: "modal", index: 1, hint: hint)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        await tab.settle()

        if hint == .sheet {
            tab.session.navigation.activeSheet = nil
        } else {
            tab.session.navigation.activeFullScreenCover = nil
        }
        if !isImmediate {
            #expect(await waitUntil { tab.window.window.sheets.isEmpty })
        }
        tab.fail()
        #expect(await waitUntil { tab.session.lastNavigationError == "Offline" })
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        #expect(tab.session.navigation.topEntry?.id == "modal")
        #expect(!tab.session.page(for: tab.session.navigation.topEntry).isFrozen)
        await tab.settle()
        #expect(tab.window.window.sheets.count == 1)
        await tab.close()
    }
}

/// How far a scroll view has moved away from where it should stay.
@MainActor
private final class Jumps: NSObject {
    private(set) var positions: [CGFloat] = []
    private let y: CGFloat

    init(of scrollView: NSScrollView, from y: CGFloat) {
        self.y = y
        super.init()
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(move), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
    }

    @objc private func move(_ notification: Notification) {
        guard let position = (notification.object as? NSView)?.bounds.minY, abs(position - y) > 1 else { return }
        positions.append(position)
    }
}

/// A tab in a window, and an engine that sends it whatever a test wants.
@MainActor
private final class TestTab {
    struct Markup {
        let text: String

        static func stack(_ children: String) -> Markup {
            Markup(text: "<vml><body><NavigationStack>\(children)</NavigationStack></body></vml>")
        }

        static func plain(_ children: String) -> Markup {
            Markup(text: "<vml><body>\(children)</body></vml>")
        }
    }

    let host = ProgrammaticMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    /// Every page has nodes with other numbers.
    private var nextID: FyreNodeID = 1

    init(_ markup: Markup) async throws {
        engine = FyreEngine(host: host)
        engine.additionalSites = ["https://fyre.local"]
        session = try await engine.openTab()
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400))
        try show(markup, key: "home", index: 0)
        #expect(await waitUntil { self.isTopOfStack("home") })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func parse(_ vml: String) throws -> FyreSubtreeNode {
        let root = try LocalVMLParser.parse(vml, startingNodeID: &nextID)
        return root.kind == .document ? try #require(root.children.first) : root
    }

    /// Sends a page as an engine does: first its nodes, and then the event.
    func show(_ markup: Markup, key: String, index: Int, hint: FyrePresentationHint? = nil) throws {
        let page = try LocalVMLParser.parse(markup.text, startingNodeID: &nextID)
        let root = FyreSubtreeNode(id: nextID, kind: .document, children: page.kind == .document ? page.children : [page])
        nextID += 1
        send([.resetDocument(root: root)])
        event(.committed, key: key, index: index, hint: hint)
    }

    func send(_ ops: [RenderOp]) {
        _ = host.emitOps(tabID: session.id, ops: ops)
    }

    func event(_ kind: FyreNavigationKind, key: String, index: Int, hint: FyrePresentationHint? = nil) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id,
            kind: kind,
            url: URL(string: "https://fyre.local/\(key)")!,
            entryIndex: index,
            entryKey: key,
            presentationHint: hint
        ))
    }

    /// The engine cannot go back.
    func fail() {
        host.emitNavigationFailure(tabID: session.id, url: URL(string: "https://fyre.local/home")!, errorDescription: "Offline")
    }

    /// The elements that the user has tapped.
    var taps: [FyreNodeID] {
        host.recordedInputs.compactMap { if case .activate(let nodeID) = $0.event { nodeID } else { nil } }
    }

    /// The texts that the user has typed.
    var texts: [String] {
        host.recordedInputs.compactMap { input in
            if case .editControl(_, .text(let text, _, _), _, _) = input.event { text } else { nil }
        }
    }

    func isTopOfStack(_ key: String) -> Bool {
        session.navigation.topPageEntry?.id == key && session.navigation.activeCommittedEntryKey == key
    }

    func node(where matches: (FyreNode) -> Bool) -> FyreNode? {
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            if matches(node) { return node }
            stack += node.children.reversed()
        }
        return nil
    }

    var scrollViews: [NSScrollView] { window.all(NSScrollView.self) }

    /// Returns every position that the scroll view has from now on, if it is another one.
    func scroll(_ scrollView: NSScrollView, to y: CGFloat) -> Jumps {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window.layout()
        return Jumps(of: scrollView, from: y)
    }

    /// Waits until nothing moves any more.
    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return scrollViews.map(\.contentView.bounds)
        }
    }
}

extension HostedWindow {
    fileprivate func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views = [hosting as NSView]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }
}
#endif
