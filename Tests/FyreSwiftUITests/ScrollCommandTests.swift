#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// What a page's `scrollTo` and `scrollIntoView` move.
@Suite("Scroll Commands", .oneAtATime)
@MainActor
struct ScrollCommandTests {
    enum Container: CaseIterable {
        case vStack, lazyVStack, list, table, form, reorderableStack, reorderableList

        /// On macOS 27.0, `ScrollViewProxy` cannot scroll a list with `reorderContainer`, also in SwiftUI alone.
        static var allCases: [Self] {
            let others: [Self] = [.vStack, .lazyVStack, .list, .table, .form, .reorderableStack]
            return if #available(macOS 27.3, *) { others + [.reorderableList] } else { others }
        }

        private static let reorderable = "reorderable().reorderContainer(move: moved)"

        /// A page of 400 points height with one container. It shows about 10 rows at a time.
        func page(rowCount: Int) -> String {
            let rows = (0..<rowCount).map(row).joined()
            switch self {
            case .vStack: return #"<ScrollView id="it"><VStack id="rows">\#(rows)</VStack></ScrollView>"#
            case .lazyVStack: return #"<ScrollView id="it"><LazyVStack id="rows">\#(rows)</LazyVStack></ScrollView>"#
            case .list: return #"<List id="it">\#(rows)</List>"#
            case .table: return #"<Table id="it"><TableColumn title="Name" />\#(rows)</Table>"#
            case .reorderableStack:
                return #"<ScrollView id="it"><LazyVStack id="rows" style="\#(Self.reorderable)">\#(rows)</LazyVStack></ScrollView>"#
            case .reorderableList: return #"<List id="it" style="\#(Self.reorderable)">\#(rows)</List>"#
            case .form: return #"<Form id="it" style="formStyle(.grouped)">\#(rows)</Form>"#
            }
        }

        func row(_ index: Int) -> String {
            let text = #"<Text id="text-\#(index)" style="frame(height: 40)">Row \#(index)</Text>"#
            return self == .table
                ? #"<TableRow id="row-\#(index)">\#(text)</TableRow>"#
                : #"<HStack id="row-\#(index)">\#(text)</HStack>"#
        }

        /// The parent of the rows.
        var rows: String { [.vStack, .lazyVStack, .reorderableStack].contains(self) ? "rows" : "it" }
    }

    @Test("A command that arrives with the page scrolls to its element", arguments: Container.allCases, ["row", "text"])
    func arrivesWithThePage(container: Container, target: String) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200)) {
            [.scrollIntoView(nodeID: $0("\(target)-150"), anchor: .bottom)]
        }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    @Test("A command scrolls to a row that arrives with it", arguments: Container.allCases)
    func arrivesWithARow(container: Container) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200))
        defer { page.close() }
        #expect(await page.stillShows("text-0"))

        try page.add(container.row(200), to: container.rows, after: "row-199") {
            [.scrollIntoView(nodeID: $0("row-200"), anchor: .bottom)]
        }
        #expect(await page.stillShows("text-200"))
    }

    @Test("A command scrolls to rows far away, and back", arguments: Container.allCases, [false, true])
    func farAway(container: Container, animated: Bool) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200))
        defer { page.close() }
        #expect(await page.stillShows("text-0"))

        for (row, anchor) in [(150, FyreScrollAnchor.top), (20, .center), (199, .bottom), (0, .nearest)] {
            page.send([.scrollIntoView(nodeID: page.id("row-\(row)"), anchor: anchor, animated: animated)])
            #expect(await page.stillShows("text-\(row)"), "Row \(row) is not on screen")
        }
    }

    /// SwiftUI cannot scroll a list or a table to a position on a Mac.
    @Test("A command scrolls to a position", arguments: [Container.vStack, .lazyVStack, .form])
    func position(container: Container) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200)) {
            [.scrollTo(nodeID: $0("it"), x: 0, y: 300)]
        }
        defer { page.close() }
        #expect(await page.scrolls("it", to: 300))
        page.send([.scrollTo(nodeID: page.id("it"), x: 0, y: 500)])
        #expect(await page.scrolls("it", to: 500))
    }

    @Test("A command for the start of the page leads there", arguments: Container.allCases)
    func start(container: Container) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200)) { [.scrollIntoView(nodeID: $0("row-150"), anchor: .top)] }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
        page.send([.scrollTo(nodeID: page.id("page"), x: 0, y: 0)])
        #expect(await page.scrolls("it", to: 0))
        #expect(await page.stillShows("text-0"))
    }

    @Test("The start of a list is above its header, and the first row can also be higher than the window", arguments: [
        #"<Section><Text id="first" template="header">Prices</Text>_</Section>"#,
        #"<VStack><Text id="first">Prices</Text><Color style="frame(height: 900)" /></VStack>_"#,
    ], ["<List id='it'>_</List>", "<Form id='it' style='formStyle(.grouped)'>_</Form>"])
    func startOfList(content: String, container: String) async throws {
        let rows = (0..<200).map(Container.list.row).joined()
        let page = try await ScrollPage(container.replacing("_", with: content.replacing("_", with: rows))) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .top)]
        }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
        page.send([.scrollTo(nodeID: page.id("page"), x: 0, y: 0)])
        #expect(await page.stillShows("first"))
    }

    nonisolated static let sections = [
        "<Section id='it'><Text template='header'>Prices</Text>_</Section>", "<Section id='it'>_</Section>", "<Group id='it'>_</Group>",
    ]

    @Test("A command leads to the start of a section or a group, also if that is longer than the window", arguments: [
        "<List>_</List>", "<Form style='formStyle(.grouped)'>_</Form>", "<ScrollView><LazyVStack>_</LazyVStack></ScrollView>",
        "<ScrollView><VStack>_</VStack></ScrollView>",
    ], sections)
    func startOfSection(container: String, section: String) async throws {
        let rows = (0..<200).map(Container.list.row)
        let content = rows[..<100].joined() + section.replacing("_", with: rows[100..<150].joined()) + rows[150...].joined()
        let page = try await ScrollPage(container.replacing("_", with: content))
        defer { page.close() }
        #expect(await page.stillShows("text-0"))
        page.send([.scrollIntoView(nodeID: page.id("it"), anchor: .top)])
        #expect(await page.stillShows("text-100"), "\(page.place(of: "text-100"))")
        // Only the header is above it, and the padding of a list.
        #expect(await page.stillShows("text-104"), "\(page.place(of: "text-104"))")
    }

    @Test("A command that comes right after another one is not lost", arguments: 0..<12)
    func quickCommands(yields: Int) async throws {
        let page = try await ScrollPage(Container.vStack.page(rowCount: 200)) {
            [.scrollTo(nodeID: $0("it"), x: 0, y: 300)]
        }
        defer { page.close() }
        #expect(await page.scrolls("it", to: 300))
        for _ in 0..<yields { await Task.yield() }
        page.send([.scrollTo(nodeID: page.id("it"), x: 0, y: 500)])
        #expect(await page.scrolls("it", to: 500))
        for y in [100.0, 700] {
            page.send([.scrollTo(nodeID: page.id("it"), x: 0, y: y)])
            for _ in 0..<yields { await Task.yield() }
        }
        #expect(await page.scrolls("it", to: 700))
    }

    @Test("Every container reports its position", arguments: Container.allCases)
    func reports(container: Container) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200))
        defer { page.close() }
        #expect(await page.stillShows("text-0"))
        let start = try #require(await waitUntilStill { page.metrics(of: "it")?.offsetY })
        let scrollView = try #require(page.scrollViews.first)
        // The header of a table covers its top.
        let inset = Double(scrollView.contentView.contentInsets.top)
        #expect(start == 0)
        #expect(Double(scrollView.contentView.bounds.minY) == -inset)

        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 700 - inset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        #expect(await page.scrolls("it", to: 700))
        let metrics = try #require(page.metrics(of: "it"))
        #expect(metrics.contentHeight > 200 * 20)
        #expect(metrics.contentHeight == scrollView.documentView.map { Double($0.frame.height) })
        #expect(metrics.viewportHeight == 400 - inset)
    }

    /// The default style of a form does not scroll on a Mac.
    @Test("A form that does not scroll reports no position", arguments: [
        #"<ScrollView id="inner" style="frame(height: 100)"><VStack>\#(lines)</VStack></ScrollView>"#,
        #"<List id="inner" style="frame(height: 100)">\#(lines)</List>"#,
    ], [false, true])
    func formWithAScrollViewInside(inner: String, isInScrollView: Bool) async throws {
        let form = #"<Form id="form"><Text id="first">First</Text>\#(inner)</Form>"#
        let page = try await ScrollPage(isInScrollView ? "<ScrollView>\(form)</ScrollView>" : form)
        defer { page.close() }
        #expect(await page.stillShows("first"))

        let scrollView = try #require(page.scrollViews.first { $0.frame.height == 100 })
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 50))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        #expect(await page.scrolls("inner", to: 50))
        #expect(page.metrics(of: "form") == nil)
    }

    private nonisolated static let lines = (0..<50).map { "<Text>Line \($0)</Text>" }.joined()

    @Test("A command for the whole page moves only the outermost scroll view")
    func wholePage() async throws {
        let page = try await ScrollPage("""
        <ScrollView id="outer"><VStack>
            <ScrollView id="inner" style="frame(height: 100)"><VStack>\(Self.lines)</VStack></ScrollView>
            \(Self.lines)
        </VStack></ScrollView>
        """) { [.scrollTo(nodeID: $0("page"), x: 0, y: 60)] }
        defer { page.close() }
        #expect(await page.scrolls("outer", to: 60))
        #expect(page.metrics(of: "inner")?.offsetY == 0)

        page.send([.scrollTo(nodeID: page.id("page"), x: 0, y: 80), .scrollTo(nodeID: page.id("inner"), x: 0, y: 20)])
        #expect(await page.scrolls("outer", to: 80))
        #expect(await page.scrolls("inner", to: 20))
    }

    @Test("A command for the whole page moves the largest of several scroll views", arguments: ["first", "last"])
    func wholePageWithSeveralScrollViews(largest: String) async throws {
        func scrollView(_ id: String) -> String {
            let width = id == largest ? 200 : 100
            return #"<ScrollView id="\#(id)" style="frame(width: \#(width))"><VStack>\#(Self.lines)</VStack></ScrollView>"#
        }
        let page = try await ScrollPage("<HStack>\(scrollView("first"))\(scrollView("last"))</HStack>") {
            [.scrollTo(nodeID: $0("page"), x: 0, y: 60)]
        }
        defer { page.close() }
        #expect(await page.scrolls(largest, to: 60))
        #expect(page.metrics(of: largest == "first" ? "last" : "first")?.offsetY == 0)
    }

    @Test("A command is carried out once, even if its view is made again", arguments: Container.allCases)
    func once(container: Container) async throws {
        let page = try await ScrollPage(container.page(rowCount: 200)) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .bottom)]
        }
        #expect(await page.stillShows("text-150"))
        page.close()

        page.open()
        defer { page.close() }
        #expect(await page.stillShows("text-0"))
    }

    @Test("A command that was sent before the page is shown scrolls")
    func sentBeforeTheViewExists() async throws {
        let page = try await ScrollPage(Container.list.page(rowCount: 200), isShown: false) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .bottom)]
        }
        page.open()
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    @Test("A command that arrives with a pushed page scrolls it", arguments: [Container.lazyVStack, .list])
    func pushedPage(container: Container) async throws {
        let page = try await ScrollPage(#"<NavigationStack id="stack"><Text id="home">Home</Text></NavigationStack>"#)
        defer { page.close() }
        page.navigate(to: "home", entryIndex: 0)
        #expect(await page.stillShows("home"))

        let vml = #"<NavigationStack id="stack">\#(container.page(rowCount: 200))</NavigationStack>"#
        try page.load(vml) { [.scrollIntoView(nodeID: $0("row-150"))] }
        page.navigate(to: "rows", entryIndex: 1, presentationHint: .push)
        #expect(await waitUntil { page.session.navigation.path.count == 1 })
        #expect(await page.stillShows("text-150"))
    }

    @Test("A command scrolls the page around a form that does not scroll")
    func formInsideAScrollView() async throws {
        let rows = (0..<200).map(Container.form.row).joined()
        let page = try await ScrollPage(#"<ScrollView id="it"><Form>\#(rows)</Form></ScrollView>"#) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .bottom)]
        }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    /// The cards are far down on a page, and the last ones are off the screen to the right.
    @Test("A command scrolls every container around its element", arguments: ["VStack", "LazyVStack"], [false, true])
    func nestedContainers(stack: String, animated: Bool) async throws {
        let rows = (0..<200).map(Container.vStack.row)
        let cards = (0..<50).map { #"<Text id="card-\#($0)" style="frame(width: 80)">Card \#($0)</Text>"# }.joined()
        let page = try await ScrollPage("""
        <ScrollView id="page"><\(stack)>
            \(rows[..<100].joined())
            <HStack><ScrollView id="cards" axes="horizontal"><HStack>\(cards)</HStack></ScrollView></HStack>
            \(rows[100...].joined())
        </\(stack)></ScrollView>
        """)
        defer { page.close() }
        #expect(await page.stillShows("text-0"))

        page.send([.scrollIntoView(nodeID: page.id("card-40"), anchor: .center, animated: animated)])
        #expect(await page.stillShows("card-40"))
        page.send([.scrollIntoView(nodeID: page.id("text-0"), anchor: .top, animated: animated)])
        #expect(await page.stillShows("text-0"))
    }

    @Test("A command that arrives with the page scrolls a list inside a list")
    func nestedLists() async throws {
        let rows = (0..<200).map(Container.list.row)
        let page = try await ScrollPage("""
        <List>
            \(rows[..<100].joined())
            <List style="frame(height: 200)">\(rows[100...].joined())</List>
        </List>
        """) { [.scrollIntoView(nodeID: $0("row-150"), anchor: .top)] }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    /// In a `<NavigationStack>`, a bar covers the top of the page.
    @Test("A page opens where it was left", arguments: Container.allCases, [false, true])
    func restores(container: Container, hasBar: Bool) async throws {
        let rows = container.page(rowCount: 200)
        let vml = hasBar ? "<NavigationStack>\(rows)</NavigationStack>" : rows
        let row = try await reopen(vml) { page in
            page.send([.scrollIntoView(nodeID: page.id("row-150"), anchor: .top)])
            #expect(await page.stillShows("text-150"))
            return page.session.geometry.layoutBox(for: page.id("text-150"))
        } then: { page in
            #expect(await page.stillShows("text-150"))
            return page.session.geometry.layoutBox(for: page.id("text-150"))
        }
        let distance = abs(try #require(row.before).y - #require(row.after).y)
        #expect(distance < 15, "The first row is another one")
    }

    @Test("A list with sections and groups opens where it was left")
    func restoresSections() async throws {
        let rows = (0..<200).map(Container.list.row)
        let vml = """
        <List>
            <Section><Text template="header">First</Text>\(rows[..<100].joined())</Section>
            <Section><Text template="header">Second</Text><Group>\(rows[100...].joined())</Group></Section>
        </List>
        """
        _ = try await reopen(vml) { page in
            page.send([.scrollIntoView(nodeID: page.id("row-150"), anchor: .top)])
            #expect(await page.stillShows("text-150"))
        } then: { page in
            #expect(await page.stillShows("text-150"))
        }
    }

    @Test("A list and the page around it open where they were left")
    func restoresNestedContainers() async throws {
        let rows = (0..<200).map(Container.vStack.row)
        let vml = """
        <ScrollView id="outer"><VStack>
            \(rows[..<20].joined())
            <List id="inner" style="frame(height: 200)">\(rows[20..<100].joined())</List>
            \(rows[100...].joined())
        </VStack></ScrollView>
        """
        let offsets = try await reopen(vml) { page in
            page.send([.scrollIntoView(nodeID: page.id("row-60"), anchor: .top)])
            #expect(await page.stillShows("text-60"))
            page.send([.scrollTo(nodeID: page.id("outer"), x: 0, y: 900)])
            #expect(await page.scrolls("outer", to: 900))
            return page.metrics(of: "outer")?.offsetY
        } then: { page in
            #expect(await page.stillShows("text-60"))
            return page.metrics(of: "outer")?.offsetY
        }
        #expect(offsets.before == offsets.after)
    }

    /// Shows a page, saves its state, and restores the state in another session, as after a new start of the app.
    private func reopen<Result>(
        _ vml: String,
        first: (ScrollPage) async throws -> Result,
        then: (ScrollPage) async throws -> Result
    ) async throws -> (before: Result, after: Result) {
        let page = try await ScrollPage(vml)
        page.navigate(to: "page", entryIndex: 0)
        let before = try await first(page)
        // A list looks for its first row when it has come to rest.
        let lists = page.session.store.root?.nodesOfPage.values.filter { ["List", "Form", "Table"].contains($0.tagName) } ?? []
        #expect(await waitUntil { lists.allSatisfy { $0.firstRow != nil } })
        let data = try #require(FyreSessionStateRestorer().captureEncodedData(from: page.session))
        page.close()

        let nextPage = try await ScrollPage(vml)
        defer { nextPage.close() }
        nextPage.navigate(to: "page", entryIndex: 0)
        let hasArrived = await waitUntil { nextPage.session.navigation.rootEntry != nil }
        try #require(hasArrived)
        let url = nextPage.session.navigation.rootEntry?.url
        let state = FyreSessionStateRestorer().restoreIfNeeded(into: nextPage.session, from: data, defaultURL: url)
        try #require(state != nil)
        return (before, try await then(nextPage))
    }

    @Test("Of several commands the last one wins")
    func severalCommands() async throws {
        let page = try await ScrollPage(Container.lazyVStack.page(rowCount: 200)) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .bottom), .scrollTo(nodeID: $0("it"), x: 0, y: 300)]
        }
        defer { page.close() }
        #expect(await page.scrolls("it", to: 300))
        #expect(await page.stillShows("text-7"))
    }

    /// SwiftUI remembers the row or the place that it was asked for before, and wants to go back there when the content or the window gets
    /// another size.
    @Test("A view stays where the last command has scrolled it when the page grows", arguments: [Container.vStack, .lazyVStack], [
        false, true,
    ])
    func growsAfterACommand(container: Container, hasRow: Bool) async throws {
        let page = try await ScrollPage(hasRow ? following(container, row: "row-20") : container.page(rowCount: 200))
        defer { page.close() }
        if !hasRow { page.send([.scrollTo(nodeID: page.id("it"), x: 0, y: 960)]) }
        #expect(await page.scrolls("it", to: 960))
        page.send([.scrollIntoView(nodeID: page.id("row-150"), anchor: .top)])
        #expect(await page.stillShows("text-150"))

        let height = try #require(page.metrics(of: "it")?.contentHeight)
        try page.add(container.row(200), to: container.rows, after: "row-199") { _ in [] }
        #expect(await waitUntil { page.metrics(of: "it").map { $0.contentHeight > height } == true })
        #expect(await page.stillShows("text-150"), "\(page.place(of: "text-150"))")
    }

    @Test("The last command wins in an inner container, too")
    func severalCommandsForAnInnerContainer() async throws {
        let rows = (0..<200).map(Container.vStack.row)
        let page = try await ScrollPage("""
        <ScrollView id="outer"><VStack>
            \(rows[..<100].joined())
            <ScrollView id="inner" style="frame(height: 200)"><VStack>\(rows[100...].joined())</VStack></ScrollView>
        </VStack></ScrollView>
        """)
        defer { page.close() }
        #expect(await page.stillShows("text-0"))

        page.send([
            .scrollIntoView(nodeID: page.id("row-150"), anchor: .bottom),
            .scrollTo(nodeID: page.id("inner"), x: 0, y: 48),
        ])
        #expect(await page.scrolls("inner", to: 48))
        #expect(await page.stillShows("text-101"))
        #expect(page.metrics(of: "inner")?.offsetY == 48)
    }

    @Test("A command wins over the scrollPosition attribute")
    func commandAndAttribute() async throws {
        let rows = (0..<200).map(Container.vStack.row).joined()
        let page = try await ScrollPage(#"<ScrollView scrollPosition="row-20"><VStack>\#(rows)</VStack></ScrollView>"#) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .bottom)]
        }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    @Test("The scrollPosition attribute scrolls to a row far away", arguments: [Container.lazyVStack, .reorderableStack])
    func attribute(container: Container) async throws {
        let vml = container.page(rowCount: 200)
            .replacing("<ScrollView", with: #"<ScrollView scrollPosition="row-150""#)
        let page = try await ScrollPage(vml)
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
    }

    // MARK: - scrollPosition(id:)

    /// On macOS 27.0, SwiftUI never says which row is at the top of a stack with `reorderContainer`.
    private nonisolated static var stacks: [Container] {
        if #available(macOS 27.3, *) { [.vStack, .lazyVStack, .reorderableStack] } else { [.vStack, .lazyVStack] }
    }

    /// A page whose attribute `row` says which row is at the top. A row is 48 points high, with the space below it.
    private func following(_ container: Container, row: String) -> String {
        container.page(rowCount: 200)
            .replacing("<ScrollView", with: #"<ScrollView row="\#(row)" style="scrollPosition(id: attr(row), anchor: .top)""#)
            .replacing(#"id="rows" style=""#, with: #"id="rows" style="scrollTargetLayout()."#)
            .replacing(#"id="rows">"#, with: #"id="rows" style="scrollTargetLayout()">"#)
    }

    @Test("The page scrolls to a row with its attribute, and hears where the user scrolls", arguments: stacks)
    func rowPosition(container: Container) async throws {
        let page = try await ScrollPage(following(container, row: "row-150"))
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
        page.set("row", of: "it", to: "row-20")
        #expect(await page.scrolls("it", to: 20 * 48))
        #expect(page.toldRows.isEmpty)

        await page.userScrolls(by: 200)
        #expect(await waitUntil { page.toldRows == ["row-24"] }, "\(page.toldRows)")
        // The page writes down what it has heard, which moves nothing.
        page.set("row", of: "it", to: "row-24")
        #expect(await page.stillShows("text-25"))
        #expect(await page.scrolls("it", to: 1160), "\(page.metrics(of: "it")?.offsetY ?? -1)")
        page.set("row", of: "it", to: "row-0")
        #expect(await page.scrolls("it", to: 0))
        #expect(page.toldRows == ["row-24"])
    }

    @Test("A page that answers late does not hold back the user")
    func lateAnswer() async throws {
        let page = try await ScrollPage(following(.lazyVStack, row: "row-0"))
        defer { page.close() }
        #expect(await page.stillShows("text-0"))
        await page.userScrolls(by: 200, isTouching: true)
        #expect(await waitUntil { page.toldRows == ["row-4"] }, "\(page.toldRows)")
        await page.userScrolls(by: 200, isTouching: true)
        #expect(await waitUntil { page.toldRows == ["row-4", "row-8"] }, "\(page.toldRows)")
        page.set("row", of: "it", to: "row-4")
        #expect(await page.stillShows("text-9"))
        #expect(page.metrics(of: "it")?.offsetY == 400)
    }

    @Test("Of a command and the attribute, the newest one wins", arguments: stacks)
    func rowPositionAndCommands(container: Container) async throws {
        let page = try await ScrollPage(following(container, row: "row-20")) {
            [.scrollIntoView(nodeID: $0("row-150"), anchor: .top)]
        }
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
        page.set("row", of: "it", to: "row-30")
        #expect(await page.scrolls("it", to: 30 * 48))
        page.send([.scrollTo(nodeID: page.id("it"), x: 0, y: 300)])
        #expect(await page.scrolls("it", to: 300))
        await page.userScrolls(by: 100)
        #expect(await waitUntil { page.toldRows == ["row-8"] }, "\(page.toldRows)")
        page.send([.scrollIntoView(nodeID: page.id("row-150"), anchor: .top)])
        #expect(await page.stillShows("text-150"))
        // The page has heard of this row, but it is no longer there.
        page.set("row", of: "it", to: "row-8")
        #expect(await page.scrolls("it", to: 8 * 48))
        #expect(page.toldRows == ["row-8"])
    }

    @Test("A page also finds rows in a group, and ids that a style sets")
    func rowPositionInGroups() async throws {
        let rows = (0..<200).map(Container.lazyVStack.row)
        let page = try await ScrollPage("""
        <ScrollView id="it" row="row-150" style="scrollPosition(id: attr(row), anchor: .top)">
            <LazyVStack style="scrollTargetLayout()">
                \(rows[..<100].joined())<Group>\(rows[100...].joined())</Group><Text id="last" style="frame(height: 380).id('end')">End</Text>
            </LazyVStack>
        </ScrollView>
        """)
        defer { page.close() }
        #expect(await page.stillShows("text-150"))
        await page.userScrolls(by: 100)
        #expect(await waitUntil { page.toldRows == ["row-152"] }, "\(page.toldRows)")
        // Nobody knows yet why both sometimes do not come on macOS 15, so they say where everything is.
        await withKnownIssue("#354", isIntermittent: true) {
            page.set("row", of: "it", to: "row-199")
            #expect(await page.stillShows("text-199"), "\(page.place(of: "text-199"))")
            page.set("row", of: "it", to: "end")
            #expect(await page.stillShows("last"), "\(page.place(of: "last"))")
        } when: {
            isMacOS15
        }
    }

    @Test("The position is for the outer scroll view only")
    func rowPositionAroundAnotherScrollView() async throws {
        let rows = (0..<200).map(Container.vStack.row)
        let page = try await ScrollPage("""
        <ScrollView id="it" row="" style="scrollPosition(id: attr(row), anchor: .top)"><VStack style="scrollTargetLayout()">
            <ScrollView id="inner" style="frame(height: 200)"><VStack>\(rows[100...].joined())</VStack></ScrollView>
            \(rows[..<100].joined())
        </VStack></ScrollView>
        """)
        defer { page.close() }
        #expect(await page.stillShows("text-100"))
        let inner = try #require(page.scrollViews.first { $0.frame.height == 200 })
        await page.userScrolls(inner, by: 100)
        #expect(await page.scrolls("inner", to: 100))
        page.set("row", of: "it", to: "row-50")
        #expect(await page.stillShows("text-50"))
        #expect(page.metrics(of: "inner")?.offsetY == 100)
        #expect(page.toldRows.isEmpty)
    }
}

/// A page in a window of 320 by 400 points.
@MainActor
private final class ScrollPage {
    let engine: FyreEngine
    let session: FyreTabSession
    private let host = ProgrammaticMockHost()
    private var ids: [String: FyreNodeID] = [:]
    private var nextID: FyreNodeID = 1
    private var window: HostedWindow<FyreView>?

    /// The page and the `commands` arrive in one update. The id of the page itself is "page".
    init(
        _ vml: String,
        isShown: Bool = true,
        commands: ((String) -> FyreNodeID) -> [RenderOp] = { _ in [] }
    ) async throws {
        engine = FyreEngine(host: host)
        engine.additionalSites = ["https://fyre.local"]
        session = try await engine.openTab()
        // With Reduce Motion on this Mac, no scroll would be animated.
        engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "15.0", reducedMotion: false))
        if isShown { open() }
        try load(vml, commands: commands)
        let hasArrived = await waitUntil { self.session.store.root != nil }
        try #require(hasArrived)
    }

    func open() {
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400))
    }

    func close() {
        window?.close()
        window = nil
    }

    func id(_ name: String) -> FyreNodeID {
        ids[name] ?? 0
    }

    func load(_ vml: String, commands: ((String) -> FyreNodeID) -> [RenderOp]) throws {
        let root = try parse("<vml><body>\(vml)</body></vml>")
        ids["page"] = root.id
        send([.resetDocument(root: root)] + commands(id))
    }

    func navigate(to path: String, entryIndex: Int, presentationHint: FyrePresentationHint? = nil) {
        host.emitNavigation(
            FyreNavigationEvent(
                tabID: session.id,
                kind: .committed,
                url: URL(string: "https://fyre.local/\(path)")!,
                entryIndex: entryIndex,
                entryKey: path,
                presentationHint: presentationHint
            )
        )
    }

    func send(_ ops: [RenderOp]) {
        _ = host.emitOps(tabID: session.id, ops: ops)
    }

    func set(_ attribute: String, of name: String, to value: String) {
        send([.setAttribute(nodeID: id(name), name: attribute, value: value)])
    }

    /// The rows of the `change` events for "it".
    var toldRows: [String] {
        host.recordedInputs.compactMap { input in
            guard case .customEvent(id("it"), "change", let json?, false) = input.event else { return nil }
            let detail = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String]
            return detail?["attribute"] == "row" ? detail?["value"] : nil
        }
    }

    func userScrolls(_ scrollView: NSScrollView? = nil, by distance: Int32, isTouching: Bool = false) async {
        guard let scrollView = scrollView ?? scrollViews.first else { return }
        await window?.scroll(scrollView, by: distance, isTouching: isTouching)
    }

    func add(
        _ vml: String,
        to parent: String,
        after sibling: String,
        commands: ((String) -> FyreNodeID) -> [RenderOp]
    ) throws {
        let node = try #require(try parse(vml).children.first)
        send([.insertSubtree(parentID: id(parent), previousSiblingID: id(sibling), node: node)] + commands(id))
    }

    private func parse(_ vml: String) throws -> FyreSubtreeNode {
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        var nodes = [root]
        while let node = nodes.popLast() {
            if let name = node.attributes["id"] { ids[name] = node.id }
            nodes += node.children
        }
        return root
    }

    var scrollViews: [NSScrollView] {
        var found: [NSScrollView] = []
        var views: [NSView] = window.map { [$0.hosting] } ?? []
        while let view = views.popLast() {
            if let scrollView = view as? NSScrollView { found.append(scrollView) }
            views += view.subviews
        }
        return found
    }

    func metrics(of name: String) -> FyreScrollMetrics? {
        session.geometry.scrollPosition(for: id(name))
    }

    /// Where the scroll view and an element are, for the message of a test.
    func place(of name: String) -> String {
        let bounds = scrollViews.first?.contentView.bounds
        let box = session.geometry.layoutBox(for: id(name))
        return "AppKit is at \(bounds?.minY ?? -1), the tab at \(metrics(of: "it")?.offsetY ?? -1). \(name) is "
            + "\(session.geometry.isRendered(id(name)) ? "" : "not ")on the screen, at \(box.map { "\($0)" } ?? "no place"). Told: \(toldRows)"
    }

    /// Whether a container gets to this position.
    func scrolls(_ name: String, to y: Double) async -> Bool {
        await waitUntil { metrics(of: name)?.offsetY == y }
    }

    /// Whether the whole element is on screen, also once nothing moves any more.
    func stillShows(_ name: String) async -> Bool {
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let hasAppeared = await waitUntil { shows(name) }
        guard hasAppeared else { return false }
        _ = await waitUntilStill { session.geometry.layoutBox(for: id(name)) }
        return shows(name)
    }

    private func shows(_ name: String) -> Bool {
        window?.layout()
        guard session.geometry.isRendered(id(name)), let box = session.geometry.layoutBox(for: id(name)) else { return false }
        let isInHeight = box.y >= -1 && box.y + box.height <= 401
        let isInWidth = box.x >= -1 && box.x + box.width <= 321
        return box.height > 0 && isInHeight && isInWidth
    }
}
#endif
