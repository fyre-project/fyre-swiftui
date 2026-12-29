#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A page does not need a stack around its elements.
@MainActor
@Suite("Several elements at the top of a page", .oneAtATime)
struct SeveralElementsTests {
    /// Where a page can appear, or a view that it opens.
    enum Place: CaseIterable {
        case first, next, nextInTab, sheet, stackOfApp, nextInStackOfApp
        case openedView, viewInNextColumn, sheetOfStyle, link, linkInColumn

        static let ofPages = allCases.prefix { $0 != .openedView }
    }

    @Test("They stand one below the other, wherever they open", arguments: Place.allCases)
    func order(place: Place) async throws {
        let expected = try await frames(at: place) { "<VStack \($0)>\(Self.elements(""))</VStack>" }
        #expect(try await frames(at: place, of: Self.elements) == expected)
        for group in ["Group", "WebForm"] {
            let inGroup = try await frames(at: place) { "<\(group) \($0)>\(Self.elements(""))</\(group)>" }
            #expect(inGroup == expected, "\(group)")
        }
    }

    @Test("A sheet of a style stands at its own place when its window has another display scale")
    func sheetOfStyleAtOtherScale() async throws {
        func measure(_ page: (_ attributes: String) -> String) async throws -> [FyreRect] {
            let opener = """
            <VStack open="true" style="sheet(isPresented: attr(open), content: :next)">
                <Text style="frame(width: 200.5)">First</Text>\(page("template='next'"))
            </VStack>
            """
            // The window behind has 4 pixels per point (so `x = (320 - 200.5) / 2 = 59.75` is a whole pixel there),
            // while AppKit gives the sheet the real display scale (1 or 2).
            let tab = try await TestTab(.plain(opener)) { AnyView($0.environment(\.displayScale, 4)) }
            return try await rawFrames(in: tab)
        }
        let expected = try await measure { "<VStack \($0)>\(Self.elements(""))</VStack>" }
        #expect(expected.first?.x == 0)
        let rounded = Self.roundedX(expected)
        #expect(Self.roundedX(try await measure(Self.elements)) == rounded)
        for group in ["Group", "WebForm"] {
            let inGroup = try await measure { "<\(group) \($0)>\(Self.elements(""))</\(group)>" }
            #expect(Self.roundedX(inGroup) == rounded, "\(group)")
        }
    }

    @Test("When others come and go, an element keeps its view, with the text, the cursor and the scroll position", arguments: Place.ofPages)
    func others(place: Place) async throws {
        let rows = (0..<100).map { "<Text>Row \($0)</Text>" }.joined()
        let tab = try await open(at: place) { _ in
            "<ScrollView id='rows' style='frame(height: 200)'><VStack><TextField value='abc'/>\(rows)</VStack></ScrollView>"
        }
        let window = tab.window.window.sheets.first ?? tab.window.window
        let content = try #require(window.contentView)
        let scrollView = try #require(tab.window.all(NSScrollView.self, in: content).first)
        let editableField = tab.window.all(NSTextField.self, in: content).first(where: \.isEditable)
        let field = try #require(editableField)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        let jumps = tab.scroll(scrollView, to: 300)

        let element = try #require(tab.node { $0.explicitID == "rows" })
        let parent = try #require(element.parent)
        let others = try ["<Text>Above</Text>", "<Text>Below</Text>"].map(tab.parse)
        tab.host.emitMeasurement(tabID: tab.session.id, mode: .untilStopped)
        func expectNoLoss() async {
            await tab.settle()
            #expect(tab.window.all(NSScrollView.self, in: content).first === scrollView)
            #expect(tab.window.all(NSTextField.self, in: content).contains(field))
            #expect(field.stringValue == "axbc")
            #expect(window.firstResponder === editor)
            #expect(editor.selectedRange() == NSRange(location: 2, length: 0))
            #expect(jumps.positions.isEmpty)
        }
        tab.send([
            .insertSubtree(parentID: parent.id, previousSiblingID: nil, node: others[0]),
            .insertSubtree(parentID: parent.id, previousSiblingID: element.id, node: others[1]),
        ])
        #expect(await waitUntil { others.allSatisfy { tab.session.geometry.isRendered($0.id) } })
        await expectNoLoss()
        tab.send(others.map { .removeNode(nodeID: $0.id) })
        #expect(await waitUntil { others.allSatisfy { !tab.session.geometry.isRendered($0.id) } })
        await expectNoLoss()
        await tab.close()
    }

    @Test("A group or form around a text field does not shift a sibling to its sub-pixel offset", arguments: [
        "WebForm", "Group",
    ], [(99.48, 99.52), (98.96, 99.04)])
    func groupSubpixelSiblings(tag: String, widths: (top: Double, bottom: Double)) async throws {
        let children = """
        <Rectangle id="top" style="fill(.red).frame(width: \(widths.top), height: 20)" />
        <TextField id="bottom" style="frame(width: \(widths.bottom))" prompt="Name" />
        """
        let expected = try await layoutBoxes(
            in: "<VStack style='frame(width: 200)'>\(children)</VStack>",
            ids: ["top", "bottom"]
        )
        let actual = try await layoutBoxes(
            in: "<VStack style='frame(width: 200)'><\(tag)>\(children)</\(tag)></VStack>",
            ids: ["top", "bottom"]
        )
        for (index, id) in ["top", "bottom"].enumerated() {
            #expect(abs(actual[index].x - expected[index].x) < 0.01, "\(tag) #\(id): \(actual[index].x) vs \(expected[index].x)")
        }
    }

    @Test("A grid row around a text field does not shift a sibling to its sub-pixel offset")
    func gridRowSubpixelSiblings() async throws {
        let cells = """
        <Rectangle id="left" style="fill(.red).frame(width: 99.24, height: 20)" />
        <TextField id="right" style="frame(width: 100.76)" prompt="Name" />
        """
        let expected = try await layoutBoxes(
            in: "<HStack spacing='0'>\(cells)</HStack>",
            ids: ["left", "right"]
        )
        let actual = try await layoutBoxes(
            in: "<Grid horizontalSpacing='0'><GridRow>\(cells)</GridRow></Grid>",
            ids: ["left", "right"]
        )
        for (index, id) in ["left", "right"].enumerated() {
            #expect(abs(actual[index].x - expected[index].x) < 0.01, "GridRow #\(id): \(actual[index].x) vs \(expected[index].x)")
        }
    }

    @Test("A style change on a group or form keeps a text field's view, focus, text, and cursor", arguments: [
        "WebForm", "Group",
    ])
    func groupStyleKeepsFieldIdentityAndFocus(tag: String) async throws {
        let tab = try await TestTab(.plain("""
        <VStack style="frame(width: 200)">
            <\(tag) id="group">
                <Rectangle id="top" style="fill(.red).frame(width: 99.48, height: 20)" />
                <TextField id="bottom" text="Ada" style="frame(width: 99.52)" prompt="Name" />
            </\(tag)>
        </VStack>
        """))
        let window = tab.window.window
        let content = try #require(window.contentView)
        let editableField = tab.window.all(NSTextField.self, in: content).first(where: \.isEditable)
        let field = try #require(editableField)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))

        let group = try #require(tab.node { $0.explicitID == "group" })
        for style in ["padding(8)", "foregroundStyle(.red).opacity(0.5)", "bold()", ""] {
            tab.send([.setAttribute(nodeID: group.id, name: "style", value: style)])
            #expect(await waitUntil { group.attributes["style"] == style })
            await tab.settle()
            #expect(tab.window.all(NSTextField.self, in: content).contains(field), "\(tag) after '\(style)'")
            #expect(field.stringValue == "Axda", "\(tag) after '\(style)'")
            #expect(window.firstResponder === editor, "\(tag) after '\(style)'")
            #expect(editor.selectedRange() == NSRange(location: 2, length: 0), "\(tag) after '\(style)'")
        }
        await tab.close()
    }

    @Test("A scale rule on a group or form does not shift a whole-pixel text field to a sibling's sub-pixel offset", arguments: [
        "WebForm", "Group",
    ])
    func hoverScaleOnGroupDoesNotShiftWholePixelField(tag: String) async throws {
        let children = """
        <TextField id="first" style="frame(width: 100)" prompt="Name" />
        <Rectangle id="second" style="fill(.red).frame(width: 99.52, height: 20)" />
        """
        let expected = try await layoutBoxes(
            in: "<VStack style='frame(width: 200)'>\(children)</VStack>",
            ids: ["first"]
        )
        let actual = try await layoutBoxes(
            in: "<VStack style='frame(width: 200)'><\(tag)>\(children)</\(tag)></VStack>",
            css: "\(tag):hover { scaleEffect(1.1); }",
            ids: ["first"]
        )
        #expect(abs(actual[0].x - expected[0].x) < 0.01, "\(tag) #first: \(actual[0].x) vs \(expected[0].x)")
    }

    private func layoutBoxes(in body: String, css: String = "", ids: [String]) async throws -> [FyreRect] {
        let host = LocalVMLMockHost()
        let style = css.isEmpty ? "" : "<style type=\"text/swiftui+vss\">\(css)</style>"
        host.registerRoute("/page", vml: "<vml><head>\(style)</head><body>\(body)</body></vml>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240), allowsFocus: false)
        window.ignoreSafeArea()
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let frames = await waitUntilStill { () -> [FyreRect]? in
            window.layout()
            let frames = ids.compactMap { id -> FyreRect? in
                guard let node = Self.findNode(explicitID: id, in: session.store.root) else { return nil }
                return session.geometry.layoutBox(for: node.id)
            }
            return frames.count == ids.count ? frames : nil
        }
        window.close()
        await engine.shutdown()
        return try #require(frames)
    }

    private static func findNode(explicitID: String, in root: FyreNode?) -> FyreNode? {
        var stack = [root].compactMap(\.self)
        while let node = stack.popLast() {
            if node.explicitID == explicitID { return node }
            stack += node.children.reversed()
        }
        return nil
    }

    private nonisolated static func elements(_ attributes: String) -> String {
        """
        <TextField \(attributes) id="field" prompt="Name"/><Button \(attributes) id="button"><Text>Send</Text></Button>
        <List \(attributes) id="list"><Text>Row</Text></List>
        """
    }

    private nonisolated static func roundedX(_ frames: [FyreRect]) -> [FyreRect] {
        // On some Macs, such as GitHub's, SwiftUI moves a view in a group to a whole point, and one in a stack to half of one.
        frames.map { FyreRect(x: $0.x.rounded(), y: $0.y, width: $0.width, height: $0.height) }
    }

    /// Where the three elements of a page are. `page` gets the attributes of the elements at its top.
    private func frames(at place: Place, of page: (_ attributes: String) -> String) async throws -> [FyreRect] {
        let tab = try await open(at: place, page)
        return Self.roundedX(try await rawFrames(in: tab))
    }

    private func rawFrames(in tab: TestTab) async throws -> [FyreRect] {
        tab.host.emitMeasurement(tabID: tab.session.id, mode: .untilStopped)
        let frames = await waitUntilStill { () -> [FyreRect]? in
            tab.window.layout()
            let nodes = ["field", "button", "list"].compactMap { id in tab.node { $0.explicitID == id } }
            let frames = nodes.compactMap { tab.session.geometry.layoutBox(for: $0.id) }
            return frames.count == 3 ? frames : nil
        }
        await tab.close()
        return try #require(frames)
    }

    private func open(at place: Place, _ page: (_ attributes: String) -> String) async throws -> TestTab {
        func tabs(_ content: String) -> TestTab.Markup {
            .plain("<TabView><Tab title='One' value='1'><NavigationStack>\(content)</NavigationStack></Tab></TabView>")
        }
        let first = TestTab.Markup.plain("<Text>First</Text>")
        let link = "<Text>Open</Text>\(page("template='destination'"))"
        switch place {
        case .first:
            return try await TestTab(.plain(page("")))
        case .next, .sheet:
            return try await open(.plain(page("")), from: TestTab(first), as: place == .sheet ? .sheet : nil)
        case .nextInTab:
            return try await open(tabs(page("")), from: TestTab(tabs("<Text>First</Text>")))
        case .stackOfApp:
            return try await TestTab(.plain(page(""))) { view in AnyView(SwiftUI.NavigationStack { view }) }
        case .nextInStackOfApp:
            return try await open(.plain(page("")), from: TestTab(first) { view in AnyView(SwiftUI.NavigationStack { view }) })
        case .openedView, .viewInNextColumn, .sheetOfStyle:
            let style = place == .sheetOfStyle ? "sheet(isPresented: attr(open), content: :next)"
                : "navigationDestination(isPresented: attr(open), destination: :next)"
            let column = place == .viewInNextColumn ? "template='sidebar'" : ""
            let opener = "<VStack \(column) open='true' style='\(style)'><Text>First</Text>\(page("template='next'"))</VStack>"
            return try await TestTab(.plain(place != .viewInNextColumn ? opener : """
            <NavigationSplitView>\(opener)<Text template="detail">Letter</Text></NavigationSplitView>
            """))
        case .link:
            return try await follow(linkOn: .plain("<NavigationLink>\(link)</NavigationLink>"))
        case .linkInColumn:
            return try await follow(linkOn: .plain("""
            <NavigationSplitView>
                <NavigationLink template="sidebar">\(link)</NavigationLink><Text template="detail">Letter</Text>
            </NavigationSplitView>
            """))
        }
    }

    private func open(_ page: TestTab.Markup, from tab: TestTab, as hint: FyrePresentationHint? = nil) async throws -> TestTab {
        try tab.show(page, key: "next", index: 1, hint: hint)
        #expect(await waitUntil { tab.session.navigation.activeCommittedEntryKey == "next" })
        if hint == .sheet { #expect(await waitUntil { tab.window.window.sheets.count == 1 }) }
        await tab.settle()
        return tab
    }

    private func follow(linkOn page: TestTab.Markup) async throws -> TestTab {
        let tab = try await TestTab(page)
        let elements = tab.window.accessibilityElements.flatMap(\.all)
        let link = try #require(elements.first { ["AXButton", "AXLink"].contains($0.role) && $0.label == "Open" })
        #expect(link.press())
        return tab
    }
}
#endif
