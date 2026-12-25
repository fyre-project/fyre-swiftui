#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine asks where the elements are, and only then the client finds out (client-spec 3.6).
@Suite("Measurement", .oneAtATime)
@MainActor
struct MeasurementTests {
    /// Its cells are single lines of text, because then AppKit keeps the views of the rows that leave the screen.
    private static func table(
        rowCount: Int = 200, firstColumn: String = "", firstCell: String = "<Text>0</Text>"
    ) -> String {
        let rows = (0..<rowCount).map {
            #"<TableRow id="row-\#($0)">\#($0 == 0 ? firstCell : "<Text>\($0)</Text>")<HStack><Text>Text</Text></HStack></TableRow>"#
        }
        return #"<Table id="table"><TableColumn title="A" \#(firstColumn) /><TableColumn title="B" />\#(rows.joined())</Table>"#
    }

    private nonisolated static let rows = (0..<100).map { #"<Text id="row-\#($0)" style="frame(height: 40)">Row \#($0)</Text>"# }.joined()
    private nonisolated static let tableRows = (0..<100).map { #"<TableRow id="row-\#($0)"><Text>Row \#($0)</Text></TableRow>"# }.joined()

    @Test("Nothing is measured while nobody asks")
    func nobodyAsks() async throws {
        let page = try await Page("<ScrollView><VStack>\(Self.rows)</VStack></ScrollView>")
        await page.scroll(to: 100)
        await page.scroll(to: 300)
        #expect(page.session.geometry.trackedNodeCount == 0)
        await page.close()
    }

    @Test("When the engine asks once, it hears where every element is now, and nothing after that")
    func once() async throws {
        let page = try await Page("<ScrollView><VStack>\(Self.rows)</VStack></ScrollView>")
        #expect(await page.ask(.once))
        let first = try #require(page.box("row-0"))
        #expect((0..<100).allSatisfy { page.box("row-\($0)") != nil })
        #expect(page.session.geometry.renderedText(for: page.node("row-7").id) == "Row 7")

        await page.scroll(to: 100)
        #expect(page.box("row-0") == first)

        #expect(await page.ask(.once))
        #expect(page.box("row-0")?.y == first.y - 100)
        await page.close()
    }

    @Test("An answer comes after the changes that the engine has sent before its question")
    func afterACommit() async throws {
        let page = try await Page("<VStack><Text id='text'>Text</Text></VStack>")
        for height in [50.0, 80, 120] {
            page.set("style", of: "text", to: "frame(height: \(height))")
            #expect(await page.ask(.once))
            #expect(page.box("text")?.height == height)
        }
        await page.close()
    }

    @Test("The engine hears every change until it says stop")
    func untilStopped() async throws {
        let page = try await Page("<ScrollView><VStack>\(Self.rows)</VStack></ScrollView>")
        #expect(await page.ask(.untilStopped))
        let first = try #require(page.box("row-0"))
        for y in [100.0, 250] {
            await page.scroll(to: y)
            #expect(await waitUntil { page.box("row-0")?.y == first.y - y })
        }
        // One question more changes nothing about that.
        #expect(await page.ask(.once))
        await page.scroll(to: 300)
        #expect(await waitUntil { page.box("row-0")?.y == first.y - 300 })

        #expect(await page.ask(.stop))
        await page.scroll(to: 400)
        await page.scroll(to: 500)
        #expect(page.box("row-0")?.y == first.y - 300)
        await page.close()
    }

    @Test("An element that has gone while nobody asked is not on the screen in the next answer")
    func gone() async throws {
        let page = try await Page(#"""
        <ScrollView><LazyVStack>\#(Self.rows)</LazyVStack></ScrollView>
        """#)
        #expect(await page.ask(.once))
        #expect(page.isRendered("row-0"))
        #expect(!page.isRendered("row-93"))

        await page.scroll(to: 4_400)
        #expect(await waitUntil { page.node("row-93").lastReportedIsRendered && !page.node("row-0").lastReportedIsRendered })
        #expect(await page.ask(.once))
        #expect(!page.isRendered("row-0"))
        #expect(page.isRendered("row-93"))
        await page.close()
    }

    /// AppKit keeps the views of some rows that have left the screen, and SwiftUI says nothing about that.
    @Test("Of a table, only the rows on the screen are there", arguments: [FyreMeasurementMode.once, .untilStopped], [
        // Also without a cell in the first column.
        "", #"hidden="""#,
    ])
    func table(mode: FyreMeasurementMode, firstColumn: String) async throws {
        let page = try await Page(Self.table(firstColumn: firstColumn))
        #expect(await page.ask(mode))
        // Some rows leave before SwiftUI has drawn them.
        for rows in [[199], [0], [100, 199], [150, 50, 0]] {
            rows.forEach { page.tableView.scrollRowToVisible($0) }
            if mode == .once { #expect(await page.ask(.once)) }
            #expect(await waitUntil { page.wrongRows == [] }, "\(page.wrongRows)")
        }
        await page.close()
    }

    @Test("Rows of a table that come back without moving are there again")
    func tableGrows() async throws {
        let page = try await Page(Self.table())
        #expect(await page.ask(.untilStopped))
        for row in [199, 0, 30, 0] {
            page.tableView.scrollRowToVisible(row)
            #expect(await waitUntil { page.wrongRows == [] }, "\(page.wrongRows)")
        }
        page.window.window.setContentSize(CGSize(width: 300, height: 600))
        #expect(await waitUntil { page.wrongRows == [] }, "\(page.wrongRows)")
        await page.close()
    }

    @Test("The rows of a table on the screen are there after others go, after the table is sorted, and until the window closes")
    func tableChanges() async throws {
        let page = try await Page(Self.table())
        #expect(await page.ask(.untilStopped))
        for row in [199, 0, 100, 0] {
            page.tableView.scrollRowToVisible(row)
            #expect(await waitUntil { page.wrongRows == [] }, "\(page.wrongRows)")
        }
        page.change((0..<3).map { .removeNode(nodeID: page.node("row-\($0)").id) })
        #expect(await waitUntil { page.rows.count == 197 && page.wrongRows == [] }, "\(page.wrongRows)")
        page.sortRows()
        #expect(await waitUntil { page.rows.last?.explicitID == "row-3" && page.wrongRows == [] }, "\(page.wrongRows)")

        page.window.close()
        #expect(await waitUntil { !page.rows.contains { page.session.geometry.isRendered($0.id) } })
        await page.close()
    }

    @Test("After a scroll through a long table, an answer takes no longer than before")
    func longTable() async throws {
        let page = try await Page(Self.table(rowCount: 2_000))
        /// The shortest of three, because what else happens on the computer only makes it longer.
        func answerTime() async -> Duration {
            var times: [Duration] = []
            for _ in 0..<3 {
                let hasAnswered = await page.ask(.once)
                #expect(hasAnswered)
                FyreMeasurement.counts = .init()
                times.append(await processorTime { await page.session.measure() })
                let counts = FyreMeasurement.counts, measurement = page.session.measurement
                print("PROBE \(times.last!): asked \(counts.asked), answers \(counts.answers), bodies \(counts.bodies), heard \(counts.heard), "
                    + "went through \(counts.walked), in the list \(measurement.listed), rows \(measurement.listedRows)")
                fflush(stdout)
            }
            return times.min() ?? .zero
        }
        let before = await answerTime()
        for row in stride(from: 0, to: 1_000, by: 10) {
            page.tableView.scrollRowToVisible(row)
            page.window.layout()
            await Task.yield()
        }
        let after = await answerTime()
        print("PROBE before \(before), after \(after), ratio \(after / before)")
        #expect(after < before * 3, "\(after) instead of \(before)")
        await page.close()
    }

    @Test("The user stays in a text field when its row leaves the screen")
    func fieldInTable() async throws {
        let page = try await Page(Self.table(firstCell: #"<TextField id="field" />"#))
        page.window.window.makeFirstResponder(page.find(NSTextField.self))
        let field = page.node("field").id
        #expect(await waitUntil { page.session.focusedTextControlID == field })
        page.tableView.scrollRowToVisible(199)
        #expect(await page.ask(.once))
        #expect(!page.isRendered("field"))
        #expect(page.session.focusedTextControlID == field)
        await page.close()
    }

    @Test("The page knows whether an element is there that comes or goes with a new style around it", arguments: [nil, ".default"])
    func changesWithStyle(animation: String?) async throws {
        let page = try await Page(#"<ZStack id="page"><VStack id="stack"><Text id="old">Old</Text></VStack></ZStack>"#)
        #expect(await page.ask(.untilStopped))
        let (stack, old) = (page.node("stack").id, page.node("old").id)
        // SwiftUI builds the stack again, because its style has other modifiers. The one before stays on the screen until the
        // animation is over, with the element that goes. No drawing shows when that is, because the end of a fade is invisible.
        page.change(animation: animation, [
            .setResolvedStyles(nodeID: stack, statements: ["padding(8)"]),
            .insertSubtree(parentID: stack, previousSiblingID: nil, node: Page.text(1_000, "new")),
            .setAttribute(nodeID: old, name: "hidden", value: ""),
        ])
        #expect(await waitUntil { !page.isRendered("old") })
        await page.addText(2_000)
        #expect(page.isRendered("new"))
        #expect(!page.isRendered("old"))

        page.change(animation: animation, [
            .setResolvedStyles(nodeID: stack, statements: ["padding(8)", "border(.red)"]),
            .removeAttribute(nodeID: old, name: "hidden"),
            .setAttribute(nodeID: 1_000, name: "hidden", value: ""),
        ])
        #expect(await waitUntil { !page.isRendered("new") })
        await page.addText(3_000)
        #expect(page.isRendered("old"))
        #expect(!page.isRendered("new"))
        await page.close()
    }

    @Test("Every view on the screen answers", arguments: [
        #"<List>\#(rows)</List>"#,
        #"<Form style="formStyle(.grouped)">\#(rows)</Form>"#,
        #"<Table><TableColumn title="Name" /><TableRow><Text id="row-0">Ada</Text></TableRow></Table>"#,
        #"<TabView><Tab title="A" value="a"><Text id="row-0">A</Text></Tab><Tab title="B" value="b"><Text>B</Text></Tab></TabView>"#,
        #"<NavigationStack><Text id="row-0">Home</Text></NavigationStack>"#,
        #"<NavigationSplitView><Text template="sidebar">Side</Text><Text id="row-0">Main</Text></NavigationSplitView>"#,
        #"<VStack><Text id="row-0">A</Text><Group><Text>B</Text><Divider /><Spacer /></Group><Text style="hidden()">C</Text></VStack>"#,
        #"<Picker selection="a" style="pickerStyle(.segmented)"><Text tag="a" id="row-0">A</Text><Text tag="b">B</Text></Picker>"#,
        #"<Menu><Text template="label" id="row-0">More</Text><Button>Share</Button></Menu>"#,
    ])
    func everyView(vml: String) async throws {
        let page = try await Page(vml)
        // If a view did not answer, this would take longer than the test waits.
        page.session.measurement.patience = .seconds(600)
        for _ in 0..<3 {
            #expect(await page.ask(.once))
        }
        #expect(!vml.contains("<Text id=\"row-0\"") || page.box("row-0") != nil)
        await page.close()
    }

    @Test("A list opens where it was left, also if nobody has asked where its rows are")
    func savesRow() async throws {
        let page = try await Page(#"<List id="list">\#(Self.rows)</List>"#)
        page.navigate(to: "https://fyre.local/list")
        await page.scroll(to: 100)
        await page.scroll(to: 2_000)
        // The position is there at once. The system can stop the app before the list has come to rest.
        let first = try #require(FyreSessionStateRestorer().captureEncodedData(from: page.session))
        #expect(FyreRestorableSessionState.decode(from: first)?.scrollOffsets["id:list"] != nil)

        #expect(await waitUntil { page.node("list").firstRow != nil })
        let data = try #require(FyreSessionStateRestorer().captureEncodedData(from: page.session))
        let row = try #require(FyreRestorableSessionState.decode(from: data)?.scrollOffsets["id:list"]?.row)

        let box = try #require(page.node(String(row.dropFirst("id:".count))).lastReportedFrame)
        let top = try #require(page.node("list").lastReportedFrame).y
        #expect(box.y <= top + 1 && box.y + box.height > top)
        await page.close()
    }

    @Test("The place of a list that still moved when the user left the app is not lost", arguments: [
        #"<List id="it">\#(rows)</List>"#,
        #"<Form id="it" style="formStyle(.grouped)">\#(rows)</Form>"#,
        #"<Table id="it"><TableColumn title="Name" />\#(tableRows)</Table>"#,
    ])
    func savesRowOfMovingList(vml: String) async throws {
        let page = try await Page(vml)
        func savedRow() -> Int? {
            let data = FyreSessionStateRestorer().captureEncodedData(from: page.session)
            let row = data.flatMap(FyreRestorableSessionState.decode)?.scrollOffsets["id:it"]?.row
            return row.flatMap { Int($0.dropFirst("id:row-".count)) }
        }
        page.navigate(to: "https://fyre.local/list")
        await page.scroll(to: 500)
        #expect(await waitUntil { page.node("it").firstRow != nil })
        let first = try #require(savedRow())
        // From now on, it never comes to rest.
        let time = StoppedTime()
        defer { time.goOn() }
        page.session.sleep = time.wait
        await page.scroll(to: 2_000)
        if vml.hasPrefix("<List") {
            // Its rows come a moment later. Those from before were at most ten further.
            #expect(await waitUntil { (savedRow() ?? 0) > first + 10 })
            let row = try #require(savedRow())
            await page.session.measure()
            let box = try #require(page.node("row-\(row)").lastReportedFrame)
            let list = try #require(page.node("it").lastReportedFrame)
            #expect(abs(box.y - list.y) < list.height, "\(row)")
        } else {
            // On a Mac, SwiftUI keeps the old rows of these for a while. The one from the last rest is better than none.
            #expect(savedRow() != nil)
        }
        #expect(page.node("it").firstRow == nil)
        await page.close()
    }

    #if DEBUG
    @Test("The box around a highlighted element follows it")
    func highlight() async throws {
        let page = try await Page("<ScrollView><VStack>\(Self.rows)</VStack></ScrollView>")
        page.session.setHighlightedNode(page.node("row-3").id)
        #expect(await waitUntil { page.box("row-3") != nil })
        let first = try #require(page.box("row-3"))
        await page.scroll(to: 60)
        #expect(await waitUntil { page.box("row-3")?.y == first.y - 60 })

        page.session.setHighlightedNode(nil)
        await page.scroll(to: 100)
        await page.scroll(to: 200)
        #expect(page.box("row-3")?.y == first.y - 60)
        await page.close()
    }
    #endif
}

/// A page in a window that nobody sees.
@MainActor
private final class Page {
    let session: FyreTabSession
    private let engine: FyreEngine
    private let host = ProgrammaticMockHost()
    let window: HostedWindow<FyreView>

    init(_ vml: String) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID))
        ])
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 300))
        let hasAppeared = await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared }
        #expect(hasAppeared)
        _ = await settledDrawing { self.window.draw() }
    }

    /// Whether the engine hears that the client is ready. After `.stop` it does not wait for that.
    func ask(_ mode: FyreMeasurementMode) async -> Bool {
        // A scroll tells the engine about itself in the same way.
        let answers = await waitUntilStill { self.host.layoutUpdateCount } ?? 0
        host.emitMeasurement(tabID: session.id, mode: mode)
        if mode == .stop { return await waitUntil { self.session.measurement.question.request == nil } }
        return await waitUntil { self.host.layoutUpdateCount > answers }
    }

    func node(_ id: String) -> FyreNode {
        var nodes = [session.store.root!]
        while let node = nodes.popLast() {
            if node.explicitID == id { return node }
            nodes += node.children
        }
        fatalError("There is no element \(id)")
    }

    func box(_ id: String) -> FyreRect? { session.geometry.layoutBox(for: node(id).id) }

    func isRendered(_ id: String) -> Bool { session.geometry.isRendered(node(id).id) }

    func set(_ name: String, of id: String, to value: String) {
        change([.setAttribute(nodeID: node(id).id, name: name, value: value)])
    }

    func change(animation: String? = nil, _ ops: [RenderOp]) {
        host.emitOps(tabID: session.id, ops: ops, animation: animation)
    }

    static func text(_ id: FyreNodeID, _ name: String) -> FyreSubtreeNode {
        FyreSubtreeNode(id: id, kind: .element, tagName: "Text", attributes: ["id": name], children: [
            FyreSubtreeNode(id: id + 1, kind: .text, textValue: name)
        ])
    }

    /// Adds a text to the page, and waits until the page knows that it is there. So all that came before has been reported.
    /// The text must not move anything, because an element that moves reports again where it is.
    func addText(_ id: FyreNodeID) async {
        change([.insertSubtree(parentID: node("page").id, previousSiblingID: nil, node: Self.text(id, "\(id)"))])
        let isThere = await waitUntil { self.session.geometry.isRendered(id) }
        #expect(isThere)
    }

    var tableView: NSTableView { find(NSTableView.self)! }

    var rows: [FyreNode] { node("table").children.filter { $0.tagName == "TableRow" } }

    /// The rows on the screen that are not there, and the other way round. AppKit can already have those next to it.
    var wrongRows: [String] {
        window.layout()
        let onScreen = tableView.rows(in: tableView.visibleRect)
        let prepared = tableView.rows(in: tableView.preparedContentRect)
        return rows.enumerated().filter { index, row in
            // All that is in a row comes and goes with it.
            [row, row.children[1], row.children[1].children[0]].contains { node in
                session.geometry.isRendered(node.id)
                    ? !onScreen.contains(index) && !prepared.contains(index)
                    : onScreen.contains(index)
            }
        }.map { $1.explicitID! }
    }

    /// Turns the order of the rows around, in a new copy of the page.
    func sortRows() {
        func copy(_ node: FyreNode) -> FyreSubtreeNode {
            let children = node.tagName == "Table" ? node.children.filter { $0.tagName != "TableRow" } + rows.reversed() : node.children
            return FyreSubtreeNode(
                id: node.id, kind: node.kind, tagName: node.tagName, textValue: node.textValue,
                attributes: node.attributes, children: children.map(copy)
            )
        }
        change([.resetDocument(root: copy(session.store.root!))])
    }

    func navigate(to address: String) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .committed, url: URL(string: address)!, entryIndex: 0, entryKey: "page"
        ))
    }

    /// Scrolls as a user would, and waits until the page knows, and the engine too.
    func scroll(to y: Double) async {
        if let scrollView = find(NSScrollView.self) {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        let answers = host.layoutUpdateCount
        let hasScrolled = await waitUntil {
            self.window.layout()
            return self.host.layoutUpdateCount > answers
        }
        #expect(hasScrolled)
    }

    /// The first AppKit view of this type.
    func find<V: NSView>(_ type: V.Type) -> V? {
        var views = [window.hosting as NSView]
        while let view = views.popLast() {
            if let match = view as? V { return match }
            views += view.subviews
        }
        return nil
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
