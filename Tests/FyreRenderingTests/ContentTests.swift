#if !os(watchOS)
import Charts
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Elements that are no views. The client has none of the names here: these tests register them, as a package for Swift Charts would, and only
/// use what such a package can use, too.
@MainActor
@Suite("Content that is no view", .oneAtATime)
struct ContentTests {
    private struct ChartView: View {
        let node: FyreNode
        @Environment(\.fyreContext) private var page

        var body: some View {
            Chart {
                ForEach(page.content(of: node, as: AnyChartContent.self)) { $0.content }
            }
        }
    }

    private struct Missing: LocalizedError {
        let name: String
        var errorDescription: String? { "'\(name)' is missing." }
    }

    private let registry: FyreElementRegistry = {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Chart") { ChartView(node: $0) }
        registry.registerContent("BarMark") { node, page in
            guard let y = node.finiteDouble(for: "y") else { throw Missing(name: "y") }
            let width = node.attributeValue(for: "width", expected: "a share such as \"50%\"", session: page.session) { text in
                text.hasSuffix("%") ? Double(text.dropLast()).map { MarkDimension.ratio($0 / 100) } : nil
            }
            return AnyChartContent(BarMark(x: .value("x", node.attributeValue(for: "x") ?? ""), y: .value("y", y), width: width ?? .automatic))
        }
        registry.registerContent("RuleMark") { node, _ in
            AnyChartContent(RuleMark(y: .value("y", node.finiteDouble(for: "y") ?? 0)))
        }
        registry.registerContent("Plot") { node, page in
            AnyChartContent(Plot { ForEach(page.content(of: node, as: AnyChartContent.self)) { $0.content } })
        }
        registry.registerContentModifier("foregroundStyle") { arguments in
            if let city = arguments.callIfPresent("by", named: "value") {
                let value = PlottableValue.value(try city.value(at: 0, as: String.self), try city.value(at: 1, as: String.self))
                return { (mark: AnyChartContent) in AnyChartContent(mark.foregroundStyle(by: value)) }
            }
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.foregroundStyle(style)) }
        }
        registry.registerContentModifier("cornerRadius") { arguments in
            let radius: CGFloat = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.cornerRadius(radius)) }
        }
        registry.registerContentModifier("annotation") { arguments in
            let content: FyreTemplate = try arguments.value("content")
            return { (mark: AnyChartContent) in AnyChartContent(mark.annotation { content }) }
        }
        return registry
    }()

    @Test("The marks of a chart look as in Swift Charts, with their styles and with views of their own")
    func marks() async throws {
        try await expectMatch("""
        <vml>
            <head><style>.city { foregroundStyle(attr(tint type(<color>))); }</style></head>
            <body>
                <Chart>
                    <BarMark class="city" x="Berlin" y="4" tint="#4f46e5"/>
                    <Group>
                        <BarMark class="city" x="Paris" y="2" tint="#ff0000" style="cornerRadius(12).annotation(content: :note)">
                            <Text template="note">Two</Text>
                        </BarMark>
                    </Group>
                    <BarMark hidden="hidden" x="Rome" y="9"/>
                    <Plot style="foregroundStyle(.green)"><RuleMark y="1"/><RuleMark y="3"/></Plot>
                    <Text template="note">Not this one</Text>
                </Chart>
            </body>
        </vml>
        """, registry: registry) {
            Chart {
                BarMark(x: .value("x", "Berlin"), y: .value("y", 4.0)).foregroundStyle(Color(red: 79 / 255, green: 70 / 255, blue: 229 / 255))
                BarMark(x: .value("x", "Paris"), y: .value("y", 2.0)).foregroundStyle(Color(red: 1, green: 0, blue: 0))
                    .cornerRadius(12).annotation { Text("Two") }
                Plot {
                    RuleMark(y: .value("y", 1.0))
                    RuleMark(y: .value("y", 3.0))
                }
                .foregroundStyle(.green)
            }
        }
    }

    @Test("A modifier reads a call in one of its arguments, so each city gets a color")
    func calls() async throws {
        try await expectMatch("""
        <Chart>
            <BarMark x="2025" y="4" city="Berlin" style='foregroundStyle(by: .value("City", attr(city)))'/>
            <BarMark x="2025" y="2" city="Paris" style='foregroundStyle(by: .value("City", attr(city)))'/>
        </Chart>
        """, registry: registry) {
            Chart {
                BarMark(x: .value("x", "2025"), y: .value("y", 4.0)).foregroundStyle(by: .value("City", "Berlin"))
                BarMark(x: .value("x", "2025"), y: .value("y", 2.0)).foregroundStyle(by: .value("City", "Paris"))
            }
        }
    }

    @Test("An element reads an attribute in its own way, and the author of the page reads what a wrong one should be", arguments: [
        ("50%", MarkDimension.ratio(0.5), nil),
        (" 20% ", .ratio(0.2), nil),
        ("", .automatic, nil),
        (".ratio(0.5)", .automatic, #"Ignored invalid attribute width=".ratio(0.5)" (expected a share such as "50%")."#),
    ])
    func ownAttribute(width: String, dimension: MarkDimension, message: String?) async throws {
        let page = "<Chart><BarMark x='a' y='1' width='\(width)'/><BarMark x='b' y='2'/></Chart>"
        if let message {
            let events = try await events(of: page)
            #expect(events.map(\.message) == [message])
            #expect(events.map(\.code) == ["FYRE-ATTR-001"])
        }
        // Each message comes once. A new one would stand in front of the page here.
        let more = try await captureDiagnostics {
            try await expectMatch(page, registry: registry) {
                Chart {
                    BarMark(x: .value("x", "a"), y: .value("y", 1.0), width: dimension)
                    BarMark(x: .value("x", "b"), y: .value("y", 2.0))
                }
            }
        }
        #expect(more.isEmpty)
    }

    @Test("The chart follows what a script changes: an attribute, a style, a mark that comes, and one that goes")
    func updates() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <Chart><BarMark x="a" y="1"/><BarMark x="b" y="2" tint=".red" style="foregroundStyle(attr(tint type(&lt;color>)))"/></Chart>
        """)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        page.ignoreSafeArea()
        #expect(await waitUntil { page.hasAppeared && session.hasRenderedBody })
        let chart = try #require(session.store.root.flatMap { element("Chart", in: $0) })
        let (first, second) = (chart.children[0].id, chart.children[1].id)

        func expect(
            after ops: [RenderOp], sourceLocation: SourceLocation = #_sourceLocation, @ChartContentBuilder marks: () -> some ChartContent
        ) async throws {
            host.emitOps(tabID: session.id, ops: ops)
            let stock = HostedWindow(Chart(content: marks), size: CGSize(width: 320, height: 240))
            stock.ignoreSafeArea()
            let expected = try #require(await settledDrawing { stock.draw() }, sourceLocation: sourceLocation)
            stock.close()
            let actual = try #require(await settledDrawing(expected: expected) { page.draw() }, sourceLocation: sourceLocation)
            #expect(actual.looksLike(expected), sourceLocation: sourceLocation)
        }
        func bar(_ x: String, _ y: Double) -> BarMark { BarMark(x: .value("x", x), y: .value("y", y)) }

        try await expect(after: [.setAttribute(nodeID: first, name: "y", value: "3")]) {
            bar("a", 3)
            bar("b", 2).foregroundStyle(.red)
        }
        try await expect(after: [.setAttribute(nodeID: second, name: "tint", value: ".green")]) {
            bar("a", 3)
            bar("b", 2).foregroundStyle(.green)
        }
        let mark = FyreSubtreeNode(id: 100, kind: .element, tagName: "BarMark", attributes: ["x": "c", "y": "4"])
        try await expect(after: [.insertSubtree(parentID: chart.id, previousSiblingID: first, node: mark)]) {
            bar("a", 3)
            bar("c", 4)
            bar("b", 2).foregroundStyle(.green)
        }
        try await expect(after: [.removeNode(nodeID: first)]) {
            bar("c", 4)
            bar("b", 2).foregroundStyle(.green)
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

    @Test("What is wrong with one mark leaves the others as they are, and the author of the page reads it", arguments: [
        (#"<BarMark x="b"/>"#, "FYRE-VIEW-001", "<BarMark> is left out: 'y' is missing."),
        ("<Text>b</Text>", "FYRE-VIEW-002", "<Text> cannot stand in <Chart>."),
        ("b", "FYRE-VIEW-002", "A text cannot stand in <Chart>."),
        ("<LineMark/>", "FYRE-VIEW-002", "<LineMark> cannot stand in <Chart>."),
        ("<Group style='opacity(0.5)'></Group>", "FYRE-MOD-003", "The style of <Group> does nothing here."),
    ])
    func wrongMark(mark: String, code: String, message: String) async throws {
        let events = try await events(of: "<Chart><BarMark x='a' y='1'/>\(mark)<BarMark x='c' y='3'/></Chart>")
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        try await expectMatch("<Chart><BarMark x='a' y='1'/>\(mark)<BarMark x='c' y='3'/></Chart>", registry: registry) {
            Chart {
                BarMark(x: .value("x", "a"), y: .value("y", 1.0))
                BarMark(x: .value("x", "c"), y: .value("y", 3.0))
            }
        }
    }

    @Test("A modifier that a mark does not have, or a wrong argument, leaves the mark as it is", arguments: [
        ("padding(20)", "FYRE-MOD-003", "does not work on <BarMark>"),
        ("glow(3)", "FYRE-MOD-001", "Unsupported or unknown modifier 'glow(3)'"),
        ("cornerRadius()", "FYRE-MOD-002", "missing required argument '1'"),
        ("cornerRadius(12, style: 5)", "FYRE-MOD-002", "unknown argument label 'style'"),
        (#"foregroundStyle(by: "City")"#, "FYRE-MOD-002", #"could not parse '"City"' as .value(…)"#),
        (#"foregroundStyle(by: .value("City"))"#, "FYRE-MOD-002", "value: missing required argument '2'"),
        (#"foregroundStyle(by: .value("City", "Rome", 5))"#, "FYRE-MOD-002", "value: unexpected argument count 3"),
    ])
    func wrongModifier(style: String, code: String, message: String) async throws {
        let events = try await events(of: "<Chart><BarMark x='a' y='1' style='\(style)'/></Chart>")
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        try await expectMatch("<Chart><BarMark x='a' y='1' style='\(style)'/></Chart>", registry: registry) {
            Chart { BarMark(x: .value("x", "a"), y: .value("y", 1.0)) }
        }
    }

    @Test("Outside of its view, such an element and its modifiers do nothing, and the author of the page reads that", arguments: [
        ("<HStack><Rectangle/><Spacer/><BarMark x='a' y='1'/></HStack>", "FYRE-VIEW-002", "<BarMark> is no view"),
        ("<HStack><Rectangle style='annotation(content: :note)'/><Spacer/></HStack>", "FYRE-MOD-003", "only works on elements that are no views, such as <BarMark>"),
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

    @Test("A stylesheet can ask for such an element's modifiers, and hundreds of plots in each other do not end the app")
    func supportsAndDepth() async throws {
        let plots = 400
        let deep = String(repeating: "<Plot>", count: plots) + "<BarMark x='deep' y='9'/>" + String(repeating: "</Plot>", count: plots)
        let page = """
        <vml>
            <head><style>
                @supports (cornerRadius(12)) { BarMark { cornerRadius(12); } }
                @supports (glow(3)) { BarMark { foregroundStyle(.red); } }
            </style></head>
            <body><Chart><BarMark x="a" y="1"/>\(deep)</Chart></body>
        </vml>
        """
        let events = try await events(of: page)
        #expect(events.count == 1 && events.first?.message.contains("is too deep") == true, "\(events)")
        try await expectMatch(page, registry: registry) {
            Chart { BarMark(x: .value("x", "a"), y: .value("y", 1.0)).cornerRadius(12) }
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
