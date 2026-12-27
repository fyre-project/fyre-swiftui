import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// What the packages of this repository, such as the one for charts, can do in addition to those of others.
@MainActor
@Suite("Elements of a package with arguments", .oneAtATime)
struct ElementArgumentsTests {
    private enum Stacking: String { case normalized, center }

    /// A type of another framework: `.even`, `.ratio(0.5)`, `2...5`, or `.ratio(0.5).rounded()`.
    private enum Width: AddOnValue, Equatable {
        case even, ratio(Double), between(Double, Double, isClosed: Bool), rounded(Double)

        init?(_ syntax: FyreSyntax) throws {
            let chain = syntax.chain
            if chain.count == 2, chain[1].isCall("rounded"), let ratio: Double = try chain[0].call("ratio", { try $0.value(at: 0) }) {
                self = .rounded(ratio)
            } else if chain.count > 1 {
                return nil
            } else if syntax.member == "even" {
                self = .even
            } else if let ratio: Double = try syntax.call("ratio", { try $0.value(at: 0) }) {
                self = .ratio(ratio)
            } else if let range = syntax.range, let lower: Double = range.lower.value(), let upper: Double = range.upper.value() {
                self = .between(lower, upper, isClosed: range.isClosed)
            } else {
                return nil
            }
        }
    }

    private func arguments(_ attributes: [String: String]) -> FyreArguments {
        FyreArguments(attributesOf: FyreNode(id: 1, kind: .element, tagName: "BarMark", attributes: attributes))
    }

    private func message(_ attributes: [String: String], _ read: (FyreArguments) throws -> Void) -> String? {
        do {
            try arguments(attributes).read(by: read)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @Test("An attribute is written as the argument in Swift, and a text as it is")
    func values() throws {
        let read = arguments([
            "x": #".value("Day", "Monday")"#, "y": ".value('Orders', 12)", "title": #"Rock 'n' "roll", (live)"#, "name": "red",
            "stacking": "normalized", "style": "padding(", "color": "red", "width": "20", "coordinates": "[[52.5, -13.4], [1, 2]]",
            "centered": "", "clipped": "false", "unit": ".day",
        ])
        let x = try #require(read.callIfPresent("x", named: "value"))
        #expect(try x.value(at: 0) == "Day")
        #expect(try x.value(at: 1) == "Monday")
        let y = try #require(read.callIfPresent("y", named: "value"))
        #expect(try y.valueIfPresent(at: 1, as: Double.self) == 12)
        #expect(read.callIfPresent("z", named: "value") == nil)
        #expect(read.callIfPresent("unit", named: "day") != nil)
        #expect(try read.value("title") == #"Rock 'n' "roll", (live)"#)
        #expect(try read.value("name") == "red")
        #expect(try read.value("color") == Color.red)
        #expect(try read.value("stacking", as: Stacking.self) == .normalized)
        #expect(try read.value("width") == 20.0)
        #expect(try read.value("coordinates", as: [[Double]].self) == [[52.5, -13.4], [1, 2]])
        #expect(try read.value("centered"))
        #expect(try !read.value("clipped"))
        #expect(try read.valueIfPresent("height", as: Double.self) == nil)
    }

    @Test("The author of the page reads which attribute is wrong, and an attribute that is no argument is none of its business")
    func mistakes() {
        #expect(message(["x": "20", "style": "a(", "data-row": "7"]) { let _: Double = try $0.value("x") } == nil)
        #expect(message([:]) { let _: Double = try $0.value("x") } == "BarMark: missing required argument 'x'")
        #expect(message(["x": "wide"]) { let _: Double = try $0.value("x") }
            == "BarMark: invalid value for argument 'x'. could not parse '.wide' as Double")
        #expect(message(["x": "a, b"]) { let _: Double = try $0.value("x") }
            == "BarMark: invalid value for argument 'x'. could not parse '\"a, b\"' as Double")
        #expect(message(["centered": "maybe"]) { let _: Bool = try $0.value("centered") }
            == "BarMark: invalid value for argument 'centered'. could not parse '.maybe' as Bool")
        #expect(message(["x": "20"]) { if $0.callIfPresent("x", named: "value") == nil { let _: Double = try $0.value("y") } }
            == "BarMark: invalid value for argument 'x'. could not parse '20' as .value(…)")
        #expect(message(["x": ".value(1, 2, 3)"]) { let x = $0.callIfPresent("x", named: "value"); let _: Int? = try x?.value(at: 1) }
            == "value: unexpected argument count 3, expected one of [0, 1, 2]")
    }

    @Test("A package reads the types of its framework")
    func types() throws {
        let read = arguments([
            "a": "even", "b": ".even", "c": ".ratio(0.5)", "d": "2...5", "e": "2..<5", "f": ".ratio(0.5).rounded()", "g": "[.even, .ratio(2)]",
        ])
        #expect(try read.value("a") == Width.even)
        #expect(try read.value("b") == Width.even)
        #expect(try read.value("c") == Width.ratio(0.5))
        #expect(try read.value("d") == Width.between(2, 5, isClosed: true))
        #expect(try read.value("e") == Width.between(2, 5, isClosed: false))
        #expect(try read.value("f") == Width.rounded(0.5))
        #expect(try read.value("g") == [Width.even, .ratio(2)])
        #expect(try read.valueIfPresent("h", as: Width.self) == nil)
        for (text, reason) in [
            ("odd", "BarMark: invalid value for argument 'width'. could not parse '.odd' as Width"),
            (".ratio()", "ratio: missing required argument '1'"),
            (".ratio(1, 2)", "ratio: unexpected argument count 2, expected one of [0, 1]"),
            ("[.even, 5]", "BarMark: invalid value for argument 'width'. could not parse '[.even, 5]' as Array<Width>"),
        ] {
            #expect(message(["width": text]) { read in
                if text.hasPrefix("[") { let _: [Width] = try read.value("width") } else { let _: Width = try read.value("width") }
            } == reason)
        }
    }

    @Test("A date is read and written as in every other element")
    func dates() throws {
        for text in ["2026-12-26T18:30", "2026-12-26T18:30:15", "2026-12-26T00:00"] {
            #expect(try #require(Date(inPage: text)).inPage == text)
        }
        #expect(Date(inPage: "2026-12-26")?.inPage == "2026-12-26T00:00")
        #expect(Date(inPage: "tomorrow") == nil)
    }

    @Test("When an attribute changes, the package reads the new value")
    func change() throws {
        let node = FyreNode(id: 1, kind: .element, tagName: "BarMark", attributes: ["width": "20"])
        #expect(try FyreArguments(attributesOf: node).value("width") == 20.0)
        #expect(try FyreArguments(attributesOf: node).value("width") == 20.0)
        node.attributes["width"] = "30"
        #expect(try FyreArguments(attributesOf: node).value("width") == 30.0)
        node.attributes["width"] = nil
        #expect(try FyreArguments(attributesOf: node).valueIfPresent("width", as: Double.self) == nil)
    }

    // MARK: - In a Page

    /// Content for these tests, which is no view.
    private struct Word { let text: String }

    /// What the modifiers of these tests get from the page, and how they tell it what the user wants.
    @MainActor
    private final class Record {
        var words: [String] = []
        var day: String?
        var pick: (Double?) -> Void = { _ in }
    }

    // SwiftUI never asks for the `body` of a modifier that only gives back its content. So these two change something.
    private struct Words: ViewModifier {
        let template: FyreTemplate
        let record: Record
        @Environment(\.fyreContext) private var page

        func body(content: Content) -> some View {
            let _ = record.words = template.content(in: page, as: Word.self).map(\.content.text)
            content.opacity(0.9)
        }
    }

    private struct Days: ViewModifier {
        let choice: FyreChoice
        let record: Record
        @Environment(\.fyreContext) private var page

        func body(content: Content) -> some View {
            let day = choice.text(in: page)
            let _ = record.day = day
            let _ = record.pick = { choice.tell($0, isInAttribute: $0 == day.flatMap(Double.init), in: page) }
            content.opacity(0.9)
        }
    }

    private let record = Record()
    private let host = LocalVMLMockHost()

    private func open(_ page: String) async throws -> (FyreEngine, FyreTabSession, HostedWindow<some View>) {
        let registry = FyreElementRegistry.standard(), record = record
        registry.registerContent("Word") { arguments, _ in Word(text: try arguments.value("text")) }
        registry.registerContentModifier("loud") { _ in { (word: Word) in Word(text: word.text.uppercased()) } }
        registry.registerViewModifier("words") { Words(template: try $0.value("content"), record: record) }
        registry.registerViewModifier("days", attributes: ["value"]) { Days(choice: try $0.choice("value"), record: record) }
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        return (engine, session, window)
    }

    @Test("A modifier takes content that is no view from a template, and follows its changes")
    func template() async throws {
        let (engine, session, window) = try await open("""
        <Rectangle style="words(content: :title)">
            <Word id="first" template="title" text="One"/>
            <Word template="other" text="Not this one"/>
            <Word template="title" text="two" style="loud()"/>
        </Rectangle>
        """)
        #expect(await waitUntil { record.words == ["One", "TWO"] }, "\(record.words) \(session.debugDiagnostics.map(\.message))")
        let first = try #require(session.store.root?.descendant(withID: "first"))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: first.id, name: "text", value: "Ten")])
        #expect(await waitUntil { record.words == ["Ten", "TWO"] }, "\(record.words) \(session.debugDiagnostics.map(\.message))")
        window.close()
        await engine.shutdown()
    }

    @Test("The page says what is chosen, hears once what the user wants, and nothing changes before it answers")
    func choice() async throws {
        let told = Mutex<[String]>([])
        host.onInput { _, _, event in
            if case .customEvent(_, "change", let detail?, true) = event { told.withLock { $0.append(detail) } }
        }
        let (engine, session, window) = try await open("<Rectangle id='box' day='4' style='days(value: attr(day))'/>")
        #expect(await waitUntil { record.day == "4" }, "\(session.debugDiagnostics.map(\.message))")
        record.pick(4)
        record.pick(7.5)
        record.pick(7.5)
        #expect(await waitUntil { told.withLock(\.self) == [#"{"attribute":"day","value":7.5}"#] }, "\(told.withLock(\.self))")
        #expect(record.day == "4")
        let box = try #require(session.store.root?.descendant(withID: "box"))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: box.id, name: "day", value: "7.5")])
        #expect(await waitUntil { record.day == "7.5" })
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: box.id, name: "day", value: "4")])
        #expect(await waitUntil { record.day == "4" })
        // The page has taken it back. So this is something new again.
        record.pick(7.5)
        #expect(await waitUntil { told.withLock(\.count) == 2 }, "\(told.withLock(\.self))")
        record.pick(nil)
        #expect(await waitUntil { told.withLock(\.last) == #"{"attribute":"day","value":null}"# }, "\(told.withLock(\.self))")
        #expect(told.withLock(\.count) == 3)
        window.close()
        await engine.shutdown()
    }
}
