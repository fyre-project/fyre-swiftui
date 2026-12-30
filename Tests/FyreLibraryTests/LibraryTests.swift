#if !os(watchOS)
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What a library needs that brings the elements of another framework to a page. This target is compiled as if it were in another package, so
/// it does not even see what is `package`.
@MainActor
@Suite("An add-on library", .oneAtATime)
struct LibraryTests {
    private static let size = CGSize(width: 480, height: 240)

    /// What the views and modifiers of these tests find, and what they do as SwiftUI would for a user.
    @MainActor
    private final class Record {
        var chosenDay: Binding<Date?>?
        var titles: [String] = []
        var mayScan: Bool?
        var isLifecycleScreen: Bool?
        /// Every address that a modifier has got, by the name of its element.
        var addresses: [String: Set<URL?>] = [:]
        var send: @MainActor ((any Encodable)?) -> Void = { _ in }
    }

    private let record = Record()
    private let host = LocalVMLMockHost()

    private var registry: FyreElementRegistry {
        let registry = FyreElementRegistry.standard(), record = record
        registry.registerRoadmaps()
        registry.registerView("Probe") { _ in Probe(record: record) }
        return registry
    }

    private struct Probe: View {
        let record: Record
        @Environment(\.fyreContext) private var page
        @Environment(\.chosenDay) private var chosenDay

        var body: some View {
            let _ = record.chosenDay = chosenDay
            let _ = record.mayScan = page.mayUse("com.example.scanner")
            let _ = record.isLifecycleScreen = page.isLifecycleScreen
            Text("Probe")
        }
    }

    /// `host` is another one for a test that opens several pages.
    private func open(
        _ page: String, _ registry: FyreElementRegistry? = nil, on host: LocalVMLMockHost? = nil
    ) async throws -> (FyreTabSession, HostedWindow<some View>) {
        let host = host ?? self.host
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry ?? self.registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        return (session, window)
    }

    private func element(_ name: String, in session: FyreTabSession) throws -> FyreNode {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.tagName == name { return node }
            nodes += node.children
        }
        throw CocoaError(.featureUnsupported)
    }

    private func day(_ day: Int, hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    // MARK: - In a Page

    @Test("A page shows the elements of a library with their styles, as the same views in Swift")
    func looks() async throws {
        try await expectMatch("""
        <Roadmap day="2026-12-24" style="roadmapSymbols([.flag.fill, .star]).roadmapSelection(day: attr(day))">
            <Milestone day="2026-12-01" style="tint(.green)">Version 1</Milestone>
            <Milestone day="2026-12-24" kind="holiday">Christmas Eve</Milestone>
        </Roadmap>
        """, registry: registry, size: Self.size) {
            HStack(alignment: .top) {
                Button {} label: { Label("Version 1", systemImage: "flag.fill") }.tint(.green)
                Button {} label: { Label("Christmas Eve", systemImage: "star").bold() }.tint(.primary)
            }
        }
    }

    @Test("The author of a page reads what is wrong", arguments: [
        ("<Milestone>No day</Milestone>", "", "FYRE-VIEW-001", "<Milestone> is left out: 'day' has to be a date, such as 2026-12-26."),
        (
            "<Milestone day='2026-12-26' kind='.release'>Dot</Milestone>", "", "FYRE-ATTR-001",
            #"Ignored invalid attribute kind=".release" (expected "release" or "holiday")."#
        ),
        ("", "roadmapSymbols([.flag, .heart])", "FYRE-MOD-002", "could not parse '.heart' as Symbol"),
        ("", "roadmapSymbols([.flag, .star, .flag])", "FYRE-MOD-002", "unexpected argument count 3"),
        ("", "roadmapSymbols(.flag)", "FYRE-MOD-002", "could not parse '.flag' as a list"),
        ("", #"roadmapSelection(day: "2026-12-26")"#, "FYRE-MOD-002", "as an attribute, such as attr(day)"),
    ])
    func mistakes(element: String, style: String, code: String, message: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (session, window) = try await open("<Roadmap style='\(style)'><Milestone day='2026-12-01'>First</Milestone>\(element)</Roadmap>")
        #expect(await waitUntil { !events.isEmpty })
        _ = await waitUntilStill { events.count }
        #expect(events.map(\.code) == [code])
        #expect(events.first?.message.contains(message) == true, "\(events)")
        window.close()
        await session.engine.shutdown()
    }

    @Test("What a library reports is on the console once for each element, also when SwiftUI asks again")
    func report() async throws {
        struct Reporter: View {
            let node: FyreNode
            @Environment(\.fyreContext) private var page

            var body: some View {
                let _ = page.report("There is no \(node.attributeValue(for: "place") ?? "place").", hint: "Write another 'place'.")
                Text(node.attributeValue(for: "title") ?? "")
            }
        }
        let registry = FyreElementRegistry.standard()
        registry.registerView("Reporter") { Reporter(node: $0) }
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (session, window) = try await open("<Reporter title='One' place='Atlantis'/>", registry)
        let node = try element("Reporter", in: session)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "title", value: "Two")])
        #expect(await waitUntil { node.attributeValue(for: "title") == "Two" })
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "place", value: "Eldorado")])
        #expect(await waitUntil { events.count == 2 })
        #expect(events.map(\.message) == ["There is no Atlantis.", "There is no Eldorado."])
        #expect(events.allSatisfy { $0.code == "FYRE-VIEW-002" && $0.hint == "Write another 'place'." })
        #expect(events.allSatisfy { $0.nodeSummary?.hasPrefix("<Reporter") == true })
        window.close()
        await session.engine.shutdown()
    }

    @Test("A modifier takes content that is no view from the template that the page names, and follows its changes")
    func template() async throws {
        struct Titles: ViewModifier {
            let template: FyreTemplate
            let record: Record
            @Environment(\.fyreContext) private var page

            func body(content: Content) -> some View {
                let milestones: [FyreContent<Milestone>] = page.node.map { page.content(of: $0, in: template.name) } ?? []
                let _ = record.titles = milestones.map(\.content.title)
                // SwiftUI never asks for the `body` of a modifier that only gives back its content.
                content.opacity(0.9)
            }
        }
        let registry = registry, record = record
        registry.registerViewModifier("titles") { Titles(template: try $0.value("content"), record: record) }
        let (session, window) = try await open("""
        <Rectangle style="titles(content: :next)">
            <Milestone template="next" day="2026-12-01">One</Milestone>
            <Milestone template="other" day="2026-12-02">Not this one</Milestone>
        </Rectangle>
        """, registry)
        #expect(await waitUntil { record.titles == ["One"] })
        let milestone = try element("Milestone", in: session)
        let next = FyreSubtreeNode(
            id: 100, kind: .element, tagName: "Milestone", attributes: ["template": "next", "day": "2026-12-03"],
            children: [FyreSubtreeNode(id: 101, kind: .text, textValue: "Two")]
        )
        let parent = try #require(milestone.parent)
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: parent.id, previousSiblingID: parent.children.last?.id, node: next)])
        #expect(await waitUntil { record.titles == ["One", "Two"] }, "\(record.titles)")
        window.close()
        await session.engine.shutdown()
    }

    // MARK: - Addresses

    /// `opens(url: "/terms")`
    private struct Opens: ViewModifier {
        let address: String
        let use: FyreNode.FyreURLContext
        let record: Record
        @Environment(\.fyreContext) private var page

        func body(content: Content) -> some View {
            let _ = record.addresses[page.node?.attributeValue(for: "name") ?? "", default: []].insert(page.url(address, as: use))
            content.opacity(0.9)
        }
    }

    private func registry(opening use: FyreNode.FyreURLContext) -> FyreElementRegistry {
        let registry = registry, record = record
        registry.registerViewModifier("opens") { Opens(address: try $0.value("url"), use: use, record: record) }
        return registry
    }

    @Test("The address in a style is relative to the page, as the one in an attribute", arguments: [
        ("/terms", .navigation, "https://fyre.local/terms"), ("terms?of=sale#end", .navigation, "https://fyre.local/terms?of=sale#end"),
        ("//cdn.example/a.png", .image, "https://cdn.example/a.png"), ("https://other.example/", .navigation, "https://other.example/"),
        ("mailto:a@example.com", .link, "mailto:a@example.com"),
    ] as [(String, FyreNode.FyreURLContext, String)])
    func address(address: String, use: FyreNode.FyreURLContext, complete: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (session, window) = try await open("<Rectangle name='it' style='opens(url: \"\(address)\")'/>", registry(opening: use))
        #expect(await waitUntil { record.addresses["it"] != nil })
        #expect(record.addresses["it"] == [URL(string: complete)])
        #expect(events.isEmpty, "\(events)")
        window.close()
        await session.engine.shutdown()
    }

    @Test("Without an address that a page may use, a modifier gets none, and the author reads why, once for each element", arguments: [
        ("mailto:a@example.com", "mailto:a@example.com"), ("file:///etc/hosts", "file:///etc/hosts"), ("javascript:alert(1)", "javascript:alert(1)"), ("", ""),
        ("https://me:secret@bank.example/", "https://…@bank.example/"), ("//me:secret@bank.example?a@b", "//…@bank.example?a@b"),
    ])
    func refusedAddress(address: String, shown: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let element = "<Rectangle name='it' style='opens(url: \"\(address)\")'/>"
        let (session, window) = try await open("<VStack>\(element)\(element)</VStack>", registry(opening: .navigation))
        #expect(await waitUntil { events.count >= 2 })
        let node = try self.element("Rectangle", in: session)
        // The view asks again.
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "name", value: "again")])
        #expect(await waitUntil { record.addresses["again"] != nil })
        #expect(record.addresses.values.allSatisfy { $0 == [nil] })
        #expect(events.map(\.code) == ["FYRE-MOD-002", "FYRE-MOD-002"])
        #expect(events.allSatisfy { $0.message == "Refused the address \"\(shown)\" in a style." && $0.hint?.contains("https") == true }, "\(events)")
        window.close()
        await session.engine.shutdown()
    }

    @Test("When another page covers this one, an address stays relative to its own page")
    func coveredAddress() async throws {
        func page(_ name: String) -> String {
            "<NavigationStack><Rectangle name='\(name)' style='navigationTitle(\"\(name)\"); opens(url: \"terms\")'/></NavigationStack>"
        }
        host.registerRoute("/first/page", vml: page("first"))
        host.registerRoute("/second/page", vml: page("second"))
        let engine = FyreEngine(host: host, registry: registry(opening: .navigation))
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/first/page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { record.addresses["first"] != nil })
        session.navigate(to: try #require(URL(string: "https://fyre.local/second/page")), presentationHint: .push)
        #expect(await waitUntil { record.addresses["second"] != nil })
        await host.catchUp(with: session)
        _ = await waitUntilStill { record.addresses }
        #expect(record.addresses == ["first": [URL(string: "https://fyre.local/first/terms")], "second": [URL(string: "https://fyre.local/second/terms")]])
        window.close()
        await engine.shutdown()
    }

    @Test("While another page is on its way, an address stays relative to the one that is there")
    func addressWhileLoading() async throws {
        host.registerDynamicRoute("/second/page") { _ in .later }
        let (session, window) = try await open("<Rectangle name='before' style='opens(url: \"terms\")'/>", registry(opening: .navigation))
        session.navigate(to: try #require(URL(string: "https://fyre.local/second/page")))
        #expect(await waitUntil { session.isLoading })
        let node = try element("Rectangle", in: session)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "name", value: "meanwhile")])
        #expect(await waitUntil { record.addresses["meanwhile"] != nil })
        #expect(session.isLoading)
        #expect(record.addresses["meanwhile"] == [URL(string: "https://fyre.local/terms")])
        window.close()
        await session.engine.shutdown()
    }

    @Test("A page from a server on this computer opens its own addresses, although it comes over http")
    func addressOnThisComputer() async throws {
        host.registerRoute("/page", vml: "<Rectangle name='it' style='opens(url: \"/\")'/>")
        let engine = FyreEngine(host: host, registry: registry(opening: .navigation))
        let session = try await engine.openTab(url: URL(string: "http://localhost:4000/page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { record.addresses["it"] != nil })
        #expect(record.addresses["it"] == [URL(string: "http://localhost:4000/")])
        window.close()
        await engine.shutdown()
    }

    @Test("On a screen of the app, an address is relative to the page that was there, and without one, only a whole address leads anywhere")
    func addressOnScreen() async throws {
        let screens = ["connecting", "disconnected"].map {
            """
            <VStack template="\($0)" presentation="replace">
                <Rectangle name="\($0)" style="opens(url: '/terms')"/><Rectangle name="\($0), whole" style="opens(url: 'https://other.example/')"/>
            </VStack>
            """
        }
        let bundled = "<vml><head>\(screens.joined())</head></vml>", whole = URL(string: "https://other.example/")
        host.registerRoute("/page", vml: "<Text>Hello</Text>")
        host.registerDynamicRoute("/later") { _ in .later }
        let registry = registry(opening: .navigation)

        let loading = FyreEngine(host: host, registry: registry, bundledTemplates: bundled)
        let first = HostedWindow(FyreView(url: URL(string: "https://fyre.local/later"), engine: loading, loadingIndicatorDelay: .zero), size: Self.size)
        #expect(await waitUntil { record.addresses.count == 2 })
        #expect(record.addresses == ["connecting": [nil], "connecting, whole": [whole]])
        first.close()
        await loading.shutdown()

        record.addresses = [:]
        let engine = FyreEngine(host: host, registry: registry, bundledTemplates: bundled)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        host.simulateConnectionState(tabID: session.id, state: .disconnected(reason: nil))
        #expect(await waitUntil { record.addresses["disconnected"] != nil && record.addresses["disconnected, whole"] != nil })
        #expect(record.addresses["disconnected"] == [URL(string: "https://fyre.local/terms")])
        #expect(record.addresses["disconnected, whole"] == [whole])
        window.close()
        await engine.shutdown()
    }

    // MARK: - What the User Chooses

    /// What the page has heard with `change`, in its order.
    private func changes() -> () -> [String] {
        final class Changes: Sendable { let all = Mutex<[String]>([]) }
        let changes = Changes()
        host.onInput { _, _, event in
            if case .customEvent(_, "change", let detail?, true) = event { changes.all.withLock { $0.append(detail) } }
        }
        return { changes.all.withLock(\.self) }
    }

    @Test("The page says what is chosen, hears once what the user wants, and nothing changes before it answers")
    func choice() async throws {
        let changes = changes()
        let (session, window) = try await open("""
        <VStack day="2026-12-24" style="roadmapSelection(day: attr(day))"><Probe/></VStack>
        """)
        #expect(await waitUntil { record.chosenDay?.wrappedValue == day(24) })
        // The attribute says that already, in another form.
        record.chosenDay?.wrappedValue = day(24)
        record.chosenDay?.wrappedValue = day(25, hour: 18)
        record.chosenDay?.wrappedValue = day(25, hour: 18)
        #expect(await waitUntil { !changes().isEmpty })
        await host.catchUp(with: session)
        let answer = #"{"attribute":"day","value":"2026-12-25T18:00"}"#
        #expect(changes() == [answer])
        #expect(record.chosenDay?.wrappedValue == day(24))

        let stack = try element("VStack", in: session)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: stack.id, name: "day", value: "2026-12-25T18:00")])
        #expect(await waitUntil { record.chosenDay?.wrappedValue == day(25, hour: 18) })
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: stack.id, name: "day", value: "2026-12-24")])
        #expect(await waitUntil { record.chosenDay?.wrappedValue == day(24) })
        // The page has taken it back. So this is something new again.
        record.chosenDay?.wrappedValue = day(25, hour: 18)
        record.chosenDay?.wrappedValue = nil
        #expect(await waitUntil { changes().count == 3 })
        #expect(changes() == [answer, answer, #"{"attribute":"day","value":null}"#])
        window.close()
        await session.engine.shutdown()
    }

    @Test("The page does not hear what the attribute says already, in whatever form", arguments: [
        ("5", "[5.0]", "7", #"{"attribute":"value","value":7}"#),
        ("[1, 5]", "[[1,5.0]]", "[1,6]", #"{"attribute":"value","value":[1,6]}"#),
        (#"["2026-12-01", "2026-12-05"]"#, #"[["2026-12-01T00:00","2026-12-05"]]"#, #"["a"]"#, #"{"attribute":"value","value":["a"]}"#),
        ("Rock &amp; Roll", #"["Rock & Roll"]"#, #""a/b""#, #"{"attribute":"value","value":"a/b"}"#),
        ("", "[null]", "true", #"{"attribute":"value","value":true}"#),
    ])
    func sameChoice(attribute: String, same: String, other: String, detail: String) async throws {
        struct Choose: ViewModifier {
            let attribute: FyreAttribute
            let record: Record
            @Environment(\.fyreContext) private var page

            func body(content: Content) -> some View {
                let _ = record.send = { if let value = $0 { send(value) } else { attribute.sendChange(to: String?.none, in: page) } }
                content.opacity(0.9)
            }

            private func send(_ value: some Encodable) { attribute.sendChange(to: value, in: page) }
        }
        /// Any value of JSON.
        enum Value: Codable {
            case null, flag(Bool), number(Double), text(String), list([Value])

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if container.decodeNil() {
                    self = .null
                } else if let flag = try? container.decode(Bool.self) {
                    self = .flag(flag)
                } else if let number = try? container.decode(Double.self) {
                    self = .number(number)
                } else if let text = try? container.decode(String.self) {
                    self = .text(text)
                } else {
                    self = .list(try container.decode([Value].self))
                }
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .null: try container.encodeNil()
                case .flag(let flag): try container.encode(flag)
                case .number(let number): try container.encode(number)
                case .text(let text): try container.encode(text)
                case .list(let list): try container.encode(list)
                }
            }
        }
        let registry = registry, record = record, changes = changes()
        registry.registerViewModifier("choose", attributeLabels: ["value"]) { Choose(attribute: try $0.value("value"), record: record) }
        let (session, window) = try await open("<Rectangle value='\(attribute)' style='choose(value: attr(value))'/>", registry)
        for value in try JSONDecoder().decode([Value].self, from: Data(same.utf8)) {
            if case .null = value { record.send(nil) } else { record.send(value) }
        }
        record.send(try JSONDecoder().decode(Value.self, from: Data(other.utf8)))
        #expect(await waitUntil { !changes().isEmpty })
        await host.catchUp(with: session)
        #expect(changes() == [detail])
        window.close()
        await session.engine.shutdown()
    }

    // MARK: - Arguments

    private enum Shape: String { case circle, filledCircle = "circle.fill" }

    /// What `read` makes of the arguments, or what the author of the page reads.
    private func arguments(_ arguments: String, _ read: @escaping @MainActor (FyreArguments) throws -> String) async throws -> String {
        let registry = FyreElementRegistry.standard()
        var result: String?
        registry.registerViewModifier("probe") { arguments in
            result = try read(arguments)
            return EmptyModifier()
        }
        let observer = FyreDiagnostics.addObserver { result = $0.message }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (session, window) = try await open("<Rectangle style='probe(\(arguments.replacing("<", with: "&lt;")))'/>", registry, on: LocalVMLMockHost())
        #expect(await waitUntil { result != nil })
        _ = await waitUntilStill { result }
        window.close()
        await session.engine.shutdown()
        return result ?? ""
    }

    @Test("A modifier reads dates and ranges")
    func datesAndRanges() async throws {
        let dates = try await arguments(#"Date("2026-12-26", strategy: .iso8601), "2026-12-26T18:00""#) {
            "\(try $0.value(at: 0) == day(26)) \(try $0.value(at: 1) == day(26, hour: 18))"
        }
        #expect(dates == "true true")
        let numbers = try await arguments("domain: 0.5...10") { "\(try $0.value("domain", as: ClosedRange<Double>.self))" }
        #expect(numbers == "0.5...10.0")
        let days = try await arguments(#"domain: Date("2026-12-01", strategy: .iso8601)...Date("2026-12-26", strategy: .iso8601)"#) {
            "\(try $0.value("domain") == day(1)...day(26))"
        }
        #expect(days == "true")
        for (range, type) in [("10...0", "ClosedRange<Double>"), ("0..<10", "ClosedRange<Double>")] {
            let message = try await arguments("domain: \(range)") { "\(try $0.value("domain", as: ClosedRange<Double>.self))" }
            #expect(message.contains("could not parse '\(range)' as \(type)"), "\(message)")
        }
        for text in [#""tomorrow""#, #"Date("2026-12-26")"#, #"Date("2026-02-30", strategy: .iso8601)"#, "5"] {
            let message = try await arguments(text) { "\(try $0.value(at: 0, as: Date.self))" }
            #expect(message.contains("as Date"), "\(message)")
        }
    }

    @Test("A name can have several parts, and nothing in front of a call gets lost")
    func names() async throws {
        func shape(_ arguments: FyreArguments) throws -> String {
            if let border = arguments.callIfPresent(at: 0, named: "circle.strokeBorder") { return "border \(try border.value("lineWidth", as: Int.self))" }
            return "\(try arguments.value(at: 0, as: Shape.self))"
        }
        #expect(try await arguments(".circle", shape) == "circle")
        #expect(try await arguments(".circle.fill", shape) == "filledCircle")
        #expect(try await arguments(".circle.strokeBorder(lineWidth: 2)", shape) == "border 2")
        for wrong in [".square.strokeBorder(lineWidth: 2)", ".strokeBorder(lineWidth: 2)", ".circle.strokeBorder(lineWidth: 2).fill(3)"] {
            let message = try await arguments(wrong, shape)
            #expect(message.contains("could not parse '\(wrong)' as Shape"), "\(message)")
        }

        func value(_ arguments: FyreArguments) throws -> String {
            guard let value = arguments.callIfPresent("by", named: "value") else { return "no value" }
            return try value.value(at: 0)
        }
        #expect(try await arguments(#"by: .value("City")"#, value) == "City")
        #expect(try await arguments(#"by: PlottableValue.value("City")"#, value) == "City")
        let message = try await arguments(#"by: .old.value("City")"#, value)
        #expect(message.contains("as .value(…)"), "\(message)")
    }

    @Test("A list can hold what only the library knows: its own enums and calls")
    func lists() async throws {
        func shapes(_ arguments: FyreArguments) throws -> String {
            guard let list = arguments.listIfPresent("range") else { return "no list" }
            var shapes: [String] = []
            while true {
                if let border = list.callIfPresent(at: shapes.count, named: "circle.strokeBorder") {
                    shapes.append("border \(try border.value("lineWidth", as: Int.self))")
                } else if let shape = try list.valueIfPresent(at: shapes.count, as: Shape.self) {
                    shapes.append(shape.rawValue)
                } else {
                    return shapes.joined(separator: ", ")
                }
            }
        }
        #expect(try await arguments("range: [.circle, .circle.strokeBorder(lineWidth: 2), .circle.fill]", shapes) == "circle, border 2, circle.fill")
        #expect(try await arguments("range: []", shapes).isEmpty)
        #expect(try await arguments("", shapes) == "no list")
        #expect(try await arguments("range: nil", shapes) == "no list")
        #expect(try await arguments("range: [.circle, .square]", shapes).contains("range: invalid value for argument '2'"))
        #expect(try await arguments("range: .circle", shapes).contains("could not parse '.circle' as a list"))
        let kinds = try await arguments(".including([.circle, .circle.fill])") {
            let kinds = $0.callIfPresent(at: 0, named: "including")?.listIfPresent(at: 0)
            return "\(try kinds?.value(at: 0, as: Shape.self) == .circle) \(try kinds?.value(at: 1, as: Shape.self) == .filledCircle)"
        }
        #expect(kinds == "true true")
    }

    // MARK: - What a Page May Do

    private struct Scanner: FyreCustomCapability {
        let capabilityID = "com.example.scanner"

        func respond(to call: FyrePageCall) async throws -> (any Encodable)? { nil }
    }

    @Test("A view knows whether its page may use a capability, and hears when that changes")
    func capabilities() async throws {
        let (session, window) = try await open("<Probe/>")
        #expect(record.mayScan == false)
        session.engine.registry.registerCapability(Scanner())
        #expect(await waitUntil { record.mayScan == true })
        session.engine.registry.unregisterCapability(id: "com.example.scanner")
        #expect(await waitUntil { record.mayScan == false })
        window.close()
        await session.engine.shutdown()
    }

    @Test("On a loading screen, a view knows that no page is there, and may use nothing")
    func loadingScreen() async throws {
        host.registerDynamicRoute("/page") { _ in .later }
        let engine = FyreEngine(host: host, registry: registry, bundledTemplates: "<Probe template='connecting'/>")
        engine.registry.registerCapability(Scanner())
        let window = HostedWindow(
            FyreView(url: URL(string: "https://fyre.local/page"), engine: engine, loadingIndicatorDelay: .zero), size: Self.size
        )
        #expect(await waitUntil { record.isLifecycleScreen == true })
        #expect(record.mayScan == false)
        window.close()
        await engine.shutdown()

        let (session, page) = try await open("<Probe/>", on: LocalVMLMockHost())
        #expect(await waitUntil { record.isLifecycleScreen == false })
        page.close()
        await session.engine.shutdown()
    }

    // MARK: - Dates

    @Test("A library reads a date as every element does", arguments: [
        ("2026-12-26", 26, 0), ("2026-12-26T18:00", 26, 18), (" 2026-12-26T18:00:00 ", 26, 18), ("2026-12-26 18:00", 26, 18),
    ])
    func dates(text: String, day: Int, hour: Int) throws {
        #expect(try FyreDateStrategy().parse(text) == self.day(day, hour: hour))
    }

    @Test("A date with a time zone is that moment, and what is no date throws an error")
    func otherDates() throws {
        #expect(try FyreDateStrategy().parse("2026-12-26T18:30:15.5+01:00") == Date(timeIntervalSince1970: 1_798_306_215.5))
        for text in ["", "tomorrow", "18:30", "2026-02-30", "2026-12-26T18", "2026-12-26T18:30 or later"] {
            #expect(throws: CocoaError.self) { try FyreDateStrategy().parse(text) }
        }
    }

    #if os(macOS)
    @MainActor
    private static func mountVideoPlayer() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: "<vml><body><VideoPlayer /></body></vml>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        _ = window.draw()
        window.close()
        await engine.shutdown()
    }

    @Test("A consumer app that does not link AVKit directly can render <VideoPlayer> without crashing")
    func videoPlayerWithoutDirectAVKitLink() async {
        await #expect(processExitsWith: .success) {
            try await OneAtATimeTrait.inOwnProcess { try await LibraryTests.mountVideoPlayer() }
        }
    }
    #endif
}
#endif
