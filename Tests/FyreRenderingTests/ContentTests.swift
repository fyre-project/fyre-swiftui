#if !os(watchOS)
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Elements that are no views. The client has none of the names here: these tests register them, as a library for another framework would, and only
/// use what such a library can use, too.
@MainActor
@Suite("Content that is no view", .oneAtATime)
struct ContentTests {
    /// What stands in a `<Bars>`, as a mark does in a chart. Only the view around it can show it.
    private struct Piece {
        let view: AnyView

        init(_ view: some View) { self.view = AnyView(view) }
    }

    private struct BarsView: View {
        let node: FyreNode
        @Environment(\.fyreContext) private var page

        var body: some View {
            HStack(alignment: .bottom) { ForEach(page.content(of: node, as: Piece.self)) { $0.content.view } }
        }
    }

    /// The same without a page. `share` is how much of its place the bar takes.
    private static func bar(_ size: Double, share: Double = 1) -> some View { Rectangle().frame(width: 40 * share, height: 20 * size).frame(width: 40) }

    private static func bars(@ViewBuilder _ bars: () -> some View) -> some View { HStack(alignment: .bottom, content: bars) }

    private struct Missing: LocalizedError {
        let name: String
        var errorDescription: String? { "'\(name)' is missing." }
    }

    private let registry: FyreElementRegistry = {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Bars") { BarsView(node: $0) }
        registry.registerContent("Bar") { node, page in
            guard let size = node.finiteDouble(for: "size") else { throw Missing(name: "size") }
            let share = node.attributeValue(for: "width", expected: "a share such as \"50%\"", session: page.session) { text in
                text.hasSuffix("%") ? Double(text.dropLast()).map { $0 / 100 } : nil
            }
            return Piece(bar(size, share: share ?? 1))
        }
        registry.registerContent("Pile") { node, page in
            Piece(VStack { ForEach(page.content(of: node, as: Piece.self)) { $0.content.view } })
        }
        registry.registerContentModifier("foregroundStyle") { arguments in
            if let city = arguments.callIfPresent("by", named: "value") {
                let names: [String: Color] = ["Berlin": .orange, "Paris": .purple], label = try city.value(at: 0, as: String.self)
                let color = names[try city.value(at: 1, as: String.self)]
                return { (piece: Piece) in Piece(piece.view.foregroundStyle(label == "City" ? color ?? .gray : .gray)) }
            }
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (piece: Piece) in Piece(piece.view.foregroundStyle(style)) }
        }
        registry.registerContentModifier("cornerRadius") { arguments in
            let radius: CGFloat = try arguments.value(at: 0)
            return { (piece: Piece) in Piece(piece.view.clipShape(RoundedRectangle(cornerRadius: radius))) }
        }
        registry.registerContentModifier("annotation") { arguments in
            let content: FyreTemplate = try arguments.value("content")
            return { (piece: Piece) in Piece(piece.view.overlay(alignment: .top) { content }) }
        }
        return registry
    }()

    @Test("Such elements look as the same views in Swift, with their styles and with views of their own")
    func looks() async throws {
        try await expectMatch("""
        <vml>
            <head><style>.city { foregroundStyle(attr(tint type(<color>))); }</style></head>
            <body>
                <Bars>
                    <Bar class="city" size="4" tint="#4f46e5"/>
                    <Group>
                        <Bar class="city" size="2" tint="#ff0000" style="cornerRadius(12).annotation(content: :note)">
                            <Text template="note">2</Text>
                        </Bar>
                    </Group>
                    <Bar hidden="hidden" size="9"/>
                    <Pile style="foregroundStyle(.green)"><Bar size="1"/><Bar size="3"/></Pile>
                    <Text template="note">Not this one</Text>
                </Bars>
            </body>
        </vml>
        """, registry: registry) {
            Self.bars {
                Self.bar(4).foregroundStyle(Color(red: 79 / 255, green: 70 / 255, blue: 229 / 255))
                Self.bar(2).foregroundStyle(Color(red: 1, green: 0, blue: 0)).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .top) { Text("2") }
                VStack {
                    Self.bar(1)
                    Self.bar(3)
                }
                .foregroundStyle(.green)
            }
        }
    }

    @Test("A modifier reads a call in one of its arguments, so each city gets a color")
    func calls() async throws {
        try await expectMatch("""
        <Bars>
            <Bar size="4" city="Berlin" style='foregroundStyle(by: .value("City", attr(city)))'/>
            <Bar size="2" city="Paris" style='foregroundStyle(by: .value("City", attr(city)))'/>
        </Bars>
        """, registry: registry) {
            Self.bars {
                Self.bar(4).foregroundStyle(.orange)
                Self.bar(2).foregroundStyle(.purple)
            }
        }
    }

    @Test("An element reads an attribute in its own way, and the author of the page reads what a wrong one should be", arguments: [
        ("50%", 0.5, nil),
        (" 20% ", 0.2, nil),
        ("", 1, nil),
        (".ratio(0.5)", 1, #"Ignored invalid attribute width=".ratio(0.5)" (expected a share such as "50%")."#),
    ])
    func ownAttribute(width: String, share: Double, message: String?) async throws {
        let page = "<Bars><Bar size='1' width='\(width)'/><Bar size='2'/></Bars>"
        if let message {
            let events = try await events(of: page)
            #expect(events.map(\.message) == [message])
            #expect(events.map(\.code) == ["FYRE-ATTR-001"])
        }
        // Each message comes once. A new one would stand in front of the page here.
        let more = try await captureDiagnostics {
            try await expectMatch(page, registry: registry) {
                Self.bars {
                    Self.bar(1, share: share)
                    Self.bar(2)
                }
            }
        }
        #expect(more.isEmpty)
    }

    @Test("The view follows what a script changes: an attribute, a style, an element that comes, and one that goes")
    func updates() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <Bars><Bar size="1"/><Bar size="2" tint=".red" style="foregroundStyle(attr(tint type(&lt;color>)))"/></Bars>
        """)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        page.ignoreSafeArea()
        #expect(await waitUntil { page.hasAppeared && session.hasRenderedBody })
        let bars = try #require(session.store.root.flatMap { element("Bars", in: $0) })
        let (first, second) = (bars.children[0].id, bars.children[1].id)

        func expect(
            after ops: [RenderOp], sourceLocation: SourceLocation = #_sourceLocation, @ViewBuilder pieces: () -> some View
        ) async throws {
            host.emitOps(tabID: session.id, ops: ops)
            let stock = HostedWindow(Self.bars(pieces), size: CGSize(width: 320, height: 240))
            stock.ignoreSafeArea()
            let expected = try #require(await settledDrawing { stock.draw() }, sourceLocation: sourceLocation)
            stock.close()
            let actual = try #require(await settledDrawing(expected: expected) { page.draw() }, sourceLocation: sourceLocation)
            #expect(actual.looksLike(expected), sourceLocation: sourceLocation)
        }
        try await expect(after: [.setAttribute(nodeID: first, name: "size", value: "3")]) {
            Self.bar(3)
            Self.bar(2).foregroundStyle(.red)
        }
        try await expect(after: [.setAttribute(nodeID: second, name: "tint", value: ".green")]) {
            Self.bar(3)
            Self.bar(2).foregroundStyle(.green)
        }
        let next = FyreSubtreeNode(id: 100, kind: .element, tagName: "Bar", attributes: ["size": "4"])
        try await expect(after: [.insertSubtree(parentID: bars.id, previousSiblingID: first, node: next)]) {
            Self.bar(3)
            Self.bar(4)
            Self.bar(2).foregroundStyle(.green)
        }
        try await expect(after: [.removeNode(nodeID: first)]) {
            Self.bar(4)
            Self.bar(2).foregroundStyle(.green)
        }
        page.close()
        await engine.shutdown()
    }

    private func element(_ tagName: String, in root: FyreNode) -> FyreNode? {
        var stack = [root]
        while let node = stack.popLast() {
            if node.tagName == tagName { return node }
            stack += node.children
        }
        return nil
    }

    @Test("What is wrong with one element leaves the others as they are, and the author of the page reads it", arguments: [
        ("<Bar/>", "FYRE-VIEW-001", "<Bar> is left out: 'size' is missing."),
        ("<Text>b</Text>", "FYRE-VIEW-002", "<Text> cannot stand in <Bars>."),
        ("b", "FYRE-VIEW-002", "A text cannot stand in <Bars>."),
        ("<Line/>", "FYRE-VIEW-002", "<Line> cannot stand in <Bars>."),
        ("<Group style='opacity(0.5)'></Group>", "FYRE-MOD-003", "The style of <Group> does nothing here."),
    ])
    func wrongElement(element: String, code: String, message: String) async throws {
        let events = try await events(of: "<Bars><Bar size='1'/>\(element)<Bar size='3'/></Bars>")
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        try await expectMatch("<Bars><Bar size='1'/>\(element)<Bar size='3'/></Bars>", registry: registry) {
            Self.bars {
                Self.bar(1)
                Self.bar(3)
            }
        }
    }

    @Test("A modifier that such an element does not have, or a wrong argument, leaves it as it is", arguments: [
        ("padding(20)", "FYRE-MOD-003", "does not work on <Bar>"),
        ("glow(3)", "FYRE-MOD-001", "Unsupported or unknown modifier 'glow(3)'"),
        ("cornerRadius()", "FYRE-MOD-002", "missing required argument '1'"),
        ("cornerRadius(12, style: 5)", "FYRE-MOD-002", "unknown argument label 'style'"),
        (#"foregroundStyle(by: "City")"#, "FYRE-MOD-002", #"could not parse '"City"' as .value(…)"#),
        (#"foregroundStyle(by: .value("City"))"#, "FYRE-MOD-002", "value: missing required argument '2'"),
        (#"foregroundStyle(by: .value("City", "Rome", 5))"#, "FYRE-MOD-002", "value: unexpected argument count 3"),
    ])
    func wrongModifier(style: String, code: String, message: String) async throws {
        let events = try await events(of: "<Bars><Bar size='1' style='\(style)'/></Bars>")
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        try await expectMatch("<Bars><Bar size='1' style='\(style)'/></Bars>", registry: registry) {
            Self.bars { Self.bar(1) }
        }
    }

    @Test("Outside of its view, such an element and its modifiers do nothing, and the author of the page reads that", arguments: [
        ("<HStack><Rectangle/><Spacer/><Bar size='1'/></HStack>", "FYRE-VIEW-002", "<Bar> is no view"),
        ("<HStack><Rectangle style='annotation(content: :note)'/><Spacer/></HStack>", "FYRE-MOD-003", "only works on elements that are no views, such as <Bar>"),
    ])
    func outside(page: String, code: String, message: String) async throws {
        let events = try await events(of: page)
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        try await expectMatch(page, registry: registry) {
            HStack {
                Rectangle()
                Spacer()
            }
        }
    }

    @Test("A stylesheet can ask for such an element's modifiers, and hundreds of them in each other do not end the app")
    func supportsAndDepth() async throws {
        let piles = 400
        let deep = String(repeating: "<Pile>", count: piles) + "<Bar size='9'/>" + String(repeating: "</Pile>", count: piles)
        let page = """
        <vml>
            <head><style>
                @supports (cornerRadius(12)) { Bar { cornerRadius(12); } }
                @supports (glow(3)) { Bar { foregroundStyle(.red); } }
            </style></head>
            <body><Bars><Bar size="1"/>\(deep)</Bars></body>
        </vml>
        """
        let events = try await events(of: page)
        #expect(events.count == 1 && events.first?.message.contains("is too deep") == true, "\(events)")
        try await expectMatch(page, registry: registry) {
            Self.bars { Self.bar(1).clipShape(RoundedRectangle(cornerRadius: 12)) }
        }
    }

    /// What the author of `page` reads.
    private func events(of page: String) async throws -> [FyreDiagnosticEvent] {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { !events.isEmpty })
        _ = await waitUntilStill { events.count }
        window.close()
        await engine.shutdown()
        return events
    }
}
#endif
