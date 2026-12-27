#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Pages with many elements inside each other. The main thread of an iPhone has 1 MB for its stack, that of a Mac 8 MB.
/// So these tests measure how much a page needs.
@MainActor
@Suite("Deep pages", .oneAtATime)
struct DeepPageTests {
    private static let style = [
        "padding(1)", "background(.blue)", "foregroundStyle(.white)", "cornerRadius(8)", "opacity(0.9)",
    ]
    private static let longStyle = Array(repeating: style, count: 6).flatMap(\.self)

    @Test("A page with 50 styled stacks around a text field is drawn, and leaves room for the app around it")
    func drawsPageAtLimit() async throws {
        let page = try await Page(Page.nest(49, "VStack", style: Self.style, around: [Page.text, Page.field]))
        #expect(await waitUntil { page.showsText })
        #expect(page.stack.bytes < 850_000)
        await page.close()
    }

    @Test("An element at level 51 is not drawn, and a warning says so")
    func leavesOutWhatIsTooDeep() async throws {
        var warnings: [FyreDiagnosticEvent] = []
        FyreDiagnostics.onEvent = { warnings.append($0) }
        let page = try await Page([
            Page.marker,
            Page.nest(50, "VStack", around: [Page.text] + Page.nest(9, "HStack", firstID: 3_000, around: [Page.field]))[0],
        ])
        #expect(await waitUntil { page.showsMarker && !warnings.isEmpty })
        #expect(!page.showsText)
        #expect(warnings.map(\.code) == ["FYRE-VIEW-002"])
        let warning = try #require(warnings.first)
        #expect(warning.message.contains("up to 60 elements"))
        #expect(warning.message.contains("level 51"))
        #expect(warning.message.contains("<VStack#1000>"))
        #expect(warning.nodeSummary == "<Text#2>")
        await page.close()
    }

    @Test("No element can crash an iPhone by nesting", arguments: [
        "VStack", "Group", "Section", "ScrollView", "GroupBox", "DisclosureGroup", "TextField", "NavigationLink", "Button",
        "Picker", "Unknown",
    ], [false, true])
    func survivesAnyDepth(tagName: String, isStyled: Bool) async throws {
        let deep = Page.nest(1_000, tagName, style: isStyled ? Self.style : [], around: [Page.text, Page.field])
        let page = try await Page([Page.marker] + deep)
        #expect(await waitUntil { page.showsMarker })
        #expect(page.stack.bytes < 1_000_000)
        await page.close()
    }

    @Test("Groups that hold rows of a list can not crash an iPhone by nesting")
    func survivesAnyDepthOfRows() async throws {
        let list = FyreSubtreeNode(
            id: 10, kind: .element, tagName: "List", attributes: ["selectionMode": "single"],
            children: Page.nest(1_000, "DisclosureGroup", around: [Page.text, Page.field])
        )
        let page = try await Page([Page.marker, list])
        #expect(await waitUntil { page.showsMarker })
        #expect(page.stack.bytes < 1_000_000)
        await page.close()
    }

    /// SwiftUI takes two or three times as long with every one or two more of them.
    @Test("Elements that take long to draw have a lower limit", arguments: [
        ("Button", 6), ("Toggle", 6), ("Slider", 12), ("HSplitView", 6),
    ])
    func limitsSlowElements(tagName: String, limit: Int) async throws {
        var hasWarned = false
        FyreDiagnostics.onEvent = { hasWarned = hasWarned || $0.code == "FYRE-VIEW-002" }
        let page = try await Page([Page.marker] + Page.nest(limit, tagName, around: [Page.text]))
        #expect(await waitUntil { page.showsMarker })
        #expect(!hasWarned)
        page.show([Page.marker] + Page.nest(limit + 1, tagName, around: [Page.text]))
        #expect(await waitUntil { hasWarned && !page.showsText })
        await page.close()
    }

    @Test("What a sheet, a popover, a pushed view or an overlay shows", arguments: [
        ("sheet(isPresented: attr(open), content: :slot)", true),
        ("popover(isPresented: attr(open), content: :slot)", true),
        ("navigationDestination(isPresented: attr(open), destination: :slot)", true),
        // SwiftUI draws an overlay together with the element.
        ("overlay(content: :slot)", false),
    ])
    func countsOpenedViewsFromTheirStart(style: String, isDrawn: Bool) async throws {
        let slot = FyreSubtreeNode(
            id: 10, kind: .element, tagName: "VStack", attributes: ["template": "slot"],
            children: Page.nest(30, "VStack", around: [Page.text])
        )
        let opener = FyreSubtreeNode(
            id: 11, kind: .element, tagName: "VStack", attributes: ["open": "true"],
            resolvedStyleStatements: [style], children: [slot]
        )
        let stack = FyreSubtreeNode(id: 12, kind: .element, tagName: "NavigationStack", children: [opener])
        var hasWarned = false
        FyreDiagnostics.onEvent = { hasWarned = hasWarned || $0.code == "FYRE-VIEW-002" }
        let page = try await Page(Page.nest(30, "HStack", firstID: 3_000, around: [stack]))
        #expect(await waitUntil { page.showsText || hasWarned })
        #expect(page.showsText == isDrawn)
        await page.close()
    }

    @Test("The styles around a `<NavigationStack>` leave room for a deep view that opens in it")
    func drawsDeepViewInStyledStack() async throws {
        let slot = FyreSubtreeNode(
            id: 10, kind: .element, tagName: "VStack", attributes: ["template": "slot"],
            children: Page.nest(48, "VStack", style: Self.style, around: [Page.text, Page.field])
        )
        let opener = FyreSubtreeNode(
            id: 11, kind: .element, tagName: "VStack", attributes: ["open": "true"],
            resolvedStyleStatements: ["navigationDestination(isPresented: attr(open), destination: :slot)"], children: [slot]
        )
        let stack = FyreSubtreeNode(id: 12, kind: .element, tagName: "NavigationStack", children: [opener])
        // With one more of them, the page is too deep.
        let page = try await Page(Page.nest(13, "Group", style: ["font(.title)"], firstID: 3_000, around: [stack]))
        #expect(await waitUntil { page.showsText })
        #expect(page.stack.bytes < 1_000_000)
        await page.close()
    }

    @Test("A page that gets long styles later needs no more of the stack, and is there again without them", arguments: [
        false, true,
    ], [nil, ".default"])
    func countsStylesThatComeLater(inFullCopy: Bool, animation: String?) async throws {
        let stacks = FyreNodeID(1_000)..<1_049
        let page = try await Page(Page.nest(stacks.count, "VStack", around: [Page.text, Page.field]))
        #expect(await waitUntil { page.showsText })
        func setStyle(_ style: [String]) {
            if inFullCopy {
                page.show(Page.nest(stacks.count, "VStack", style: style, around: [Page.text, Page.field]), animation: animation)
            } else {
                page.change(stacks.map { .setResolvedStyles(nodeID: $0, statements: style) }, animation: animation)
            }
        }
        setStyle(Self.longStyle)
        #expect(await waitUntil { !page.showsText })
        #expect(page.stack.bytes < 1_000_000)
        setStyle([])
        #expect(await waitUntil { page.showsText })
        await page.close()
    }

    @Test("A page whose elements a new rule can scale needs no more of the stack, either", arguments: [false, true])
    func countsRoomForEffects(isScaled: Bool) async throws {
        let stacks = FyreNodeID(1_000)..<1_049
        let page = try await Page(Page.nest(stacks.count, "VStack", style: Self.style, around: [Page.text, Page.field]))
        #expect(await waitUntil { page.showsText })
        func prepare(for modifiers: FyrePreparedModifiers, style: [String]) {
            page.change(stacks.flatMap { [
                .setResolvedStyles(nodeID: $0, statements: style), .setPreparedModifiers(nodeID: $0, modifiers: modifiers),
            ] })
        }
        prepare(for: FyrePreparedModifiers(rawValue: 1), style: Self.style + (isScaled ? ["scaleEffect(1.01)"] : []))
        #expect(await waitUntil { !page.showsText })
        #expect(page.stack.bytes < 1_000_000)
        prepare(for: [], style: Self.style)
        #expect(await waitUntil { page.showsText })
        await page.close()
    }

    @Test("What a page adds inside of long styles that came later is not drawn where it is too deep")
    func countsLaterStylesAroundNewElements() async throws {
        var hasWarned = false
        FyreDiagnostics.onEvent = { hasWarned = hasWarned || $0.code == "FYRE-VIEW-002" }
        let stacks = FyreNodeID(1_000)..<1_020
        let page = try await Page([Page.marker] + Page.nest(stacks.count, "VStack", around: []))
        #expect(await waitUntil { page.showsMarker })
        page.change(stacks.map { .setResolvedStyles(nodeID: $0, statements: Self.longStyle) })
        let content = Page.nest(29, "HStack", firstID: 3_000, around: [Page.text, Page.field])[0]
        page.change([.insertSubtree(parentID: stacks.lowerBound, previousSiblingID: nil, node: content)])
        #expect(await waitUntil { hasWarned })
        #expect(!page.showsText)
        #expect(page.stack.bytes < 1_000_000)
        await page.close()
    }

    @Test("A new style around 10,000 rows takes no time, because nothing in them is deep")
    func countsAgainOnlyNearTheLimit() {
        let rows = (0..<10_000).map {
            FyreSubtreeNode(id: 1_000 + FyreNodeID($0), kind: .element, tagName: "HStack", resolvedStyleStatements: Self.style)
        }
        let list = FyreSubtreeNode(id: 2, kind: .element, tagName: "List", children: rows)
        let store = FyreNodeStore()
        func apply(_ op: RenderOp) {
            store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: [op]))
        }
        apply(.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "body", children: [list])))
        let time = processorTime {
            for _ in 0..<500 {
                for style in [Self.style, []] { apply(.setResolvedStyles(nodeID: 2, statements: style)) }
            }
        }
        #expect(store.lastSequence == 1_001)
        #expect(time < .seconds(1))
    }

    @Test("The styles that a page gets after the user has come back to it count, too")
    func countsStylesOfReturningPage() throws {
        let store = FyreNodeStore()
        func apply(_ op: RenderOp) {
            store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: [op]))
        }
        let page = FyreSubtreeNode(id: 1, kind: .element, tagName: "body", children: Page.nest(49, "VStack", around: [Page.text]))
        apply(.resetDocument(root: page))
        let root = try #require(store.root)
        apply(.resetDocument(root: FyreSubtreeNode(id: 5_000, kind: .element, tagName: "body")))
        store.coveredRoot = { $0 == root.id ? root : nil }
        apply(.resetDocument(root: page))
        #expect(store.root === root)
        let text = try #require(store.node(for: Page.text.id))
        #expect(!text.depth.isTooDeep())
        for id in FyreNodeID(1_000)..<1_049 { apply(.setResolvedStyles(nodeID: id, statements: Self.longStyle)) }
        #expect(text.depth.isTooDeep())
    }

    @Test("After a `pushState`, what elements keep from an earlier scale still counts")
    func countsRoomForEffectsInCopy() throws {
        let store = FyreNodeStore()
        func apply(_ ops: [RenderOp]) {
            store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: ops))
        }
        let stacks = FyreNodeID(1_000)..<1_020
        let page = Page.nest(stacks.count, "VStack", style: Self.style, around: [])
        apply([.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "body", children: page))])
        // With the long style, the page is near the limit, so the store has counted everything again.
        for style in [Self.style + ["scaleEffect(1.01)"], Self.style, Self.longStyle, Self.style] {
            let modifiers = FyrePreparedModifiers(rawValue: style.contains("scaleEffect(1.01)") ? 1 : 0)
            apply(stacks.flatMap { [
                .setPreparedModifiers(nodeID: $0, modifiers: modifiers), .setResolvedStyles(nodeID: $0, statements: style),
            ] })
        }
        // The page before keeps its nodes, and this one goes on with a copy.
        _ = store.leaveNodes()
        let content = Page.nest(29, "HStack", firstID: 3_000, around: [Page.text])[0]
        apply([.insertSubtree(parentID: stacks.lowerBound, previousSiblingID: nil, node: content)])
        #expect(try #require(store.node(for: Page.text.id)).depth.isTooDeep())
    }

    @Test("An element is drawn when the page moves it to where it is not too deep, and goes when it moves back")
    func followsElementThatMoves() async throws {
        let shallow = Page.nest(49, "VStack", around: [Page.text])
        let page = try await Page(shallow)
        #expect(await waitUntil { page.showsText })
        page.show(Page.nest(45, "HStack", firstID: 3_000, around: shallow))
        #expect(await waitUntil { !page.showsText })
        page.show(shallow)
        #expect(await waitUntil { page.showsText })
        #expect(page.stack.bytes < 1_000_000)
        await page.close()
    }
}

@MainActor
private final class Page {
    static let text = FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", children: [
        FyreSubtreeNode(id: 3, kind: .text, textValue: "Deep")
    ])
    static let field = FyreSubtreeNode(id: 4, kind: .element, tagName: "TextField", controlState: .text(value: "a"))
    static let marker = FyreSubtreeNode(id: 5, kind: .element, tagName: "Text", children: [
        FyreSubtreeNode(id: 6, kind: .text, textValue: "Marker")
    ])

    let stack = StackUse()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>

    var showsText: Bool { session.geometry.isRendered(2) }
    var showsMarker: Bool { session.geometry.isRendered(5) }

    init(_ children: [FyreSubtreeNode]) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        show(children)
    }

    /// As many elements inside each other as `count` says. The innermost one has the id `firstID`.
    static func nest(
        _ count: Int,
        _ tagName: String,
        style: [String] = [],
        firstID: FyreNodeID = 1_000,
        around children: [FyreSubtreeNode]
    ) -> [FyreSubtreeNode] {
        (0..<count).reduce(children) { children, index in
            [FyreSubtreeNode(
                id: firstID + FyreNodeID(index),
                kind: .element,
                tagName: tagName,
                attributes: ["isExpanded": "true"],
                controlState: ["DisclosureGroup", "Section"].contains(tagName) ? .checked(true) : .none,
                resolvedStyleStatements: style,
                children: children
            )]
        }
    }

    func show(_ children: [FyreSubtreeNode], animation: String? = nil) {
        change([
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "body", children: children))
        ], animation: animation)
    }

    func change(_ ops: [RenderOp], animation: String? = nil) {
        host.emitOps(tabID: session.id, ops: ops, animation: animation)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
