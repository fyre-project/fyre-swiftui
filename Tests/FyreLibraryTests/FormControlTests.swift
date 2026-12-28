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

/// The form controls of a library, declared with the same public function as those of the client: one of each type. This target is
/// compiled as if it were in another package.
@MainActor
@Suite("Form controls of a library", .oneAtATime)
struct FormControlTests {
    private struct PriceRange: Codable, Equatable {
        var low: Double
        var high: Double
    }

    /// The control that the view of each element has got, by the `id` of the element.
    @MainActor
    private final class Views {
        private var controls: [String: Any] = [:]
        var count: Int { controls.count }

        func keep(_ control: Any, of id: String) { controls[id] = control }

        func callAsFunction<Value>(_ id: String, _ type: Value.Type = Value.self) throws -> FyreFormControl<Value> {
            try #require(controls[id] as? FyreFormControl<Value>, "no control with the id \(id) and this type")
        }
    }

    private struct Control<Value>: View {
        let control: FyreFormControl<Value>
        let views: Views

        var body: some View {
            let _ = views.keep(control, of: control.node.attributes["id"] ?? "")
            let _ = control.value
            Text(control.node.tagName)
        }
    }

    private final class Server: Sendable {
        let requests = Mutex<[FyreRouteRequest]>([])
        let inputs = Mutex<[FyreInputEvent]>([])
    }

    private let views = Views()
    private let server = Server()
    private let host = LocalVMLMockHost()

    private var registry: FyreElementRegistry {
        let registry = FyreElementRegistry.standard(), views = views
        func add<Value>(
            _ tagName: String, _ type: FyreControlType<Value>, _ valueAlias: String?, onlyWithValue: Bool = false,
            stateAttributes: [FyreStateAttribute] = [], sendsEachMember: Bool = false
        ) {
            registry.registerFormControl(
                tagName, type, valueAlias: valueAlias, onlyWithValue: onlyWithValue, stateAttributes: stateAttributes,
                sendsEachMember: sendsEachMember
            ) { Control(control: $0, views: views) }
        }
        add("Code", .text, "text")
        add("Agree", .checked, "isOn")
        add("Tags", .selection, "selection")
        add("Choice", .selection, "selection", onlyWithValue: true)
        add("Rating", .numeric, nil)
        add("Day", .date, "selection", stateAttributes: [FyreStateAttribute(.dayOnly, "")])
        add("Days", .multiDate, "selection")
        add("Tint", .color, "selection")
        add("Photo", .files, nil)
        add("Price", .json(PriceRange.self), "range")
        add("Span", .json(PriceRange.self), nil, sendsEachMember: true)
        return registry
    }

    /// Opens a page with a `<WebForm>` around `controls`, and waits until the views of `count` controls are there.
    private func open(_ controls: String, count: Int) async throws -> (FyreTabSession, HostedWindow<some View>) {
        host.registerRoute("/", vml: """
        <VStack>
            <WebForm id="form" action="/send" method="post">\(controls)</WebForm>
        </VStack>
        """)
        host.registerDynamicRoute("/send") { [server] request in
            server.requests.withLock { $0.append(request) }
            return .vml("<Text>Thanks</Text>")
        }
        host.onInput { [server] _, _, event in server.inputs.withLock { $0.append(event) } }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 480, height: 640))
        #expect(await waitUntil { window.hasAppeared && self.views.count >= count })
        return (session, window)
    }

    private func node(_ id: String, in session: FyreTabSession) throws -> FyreNode {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == id { return node }
            nodes += node.children
        }
        throw CocoaError(.featureUnsupported)
    }

    /// What a script of the page gets, as JSON.
    private func script(_ method: String, _ arguments: [String] = [], on id: String, in session: FyreTabSession) throws -> String {
        let answer = host.runScript(method, arguments, on: try node(id, in: session).id, in: session.id)
        guard case .value(let json)? = answer else {
            Issue.record("\(method) on \(id): \(String(describing: answer))")
            return ""
        }
        return json
    }

    /// Waits until a script gets this answer. What the user does goes out to the engine one after the other, and a script asks
    /// the engine at once, so it has to wait for the last of it.
    private func answers(
        _ method: String, on id: String, _ expected: String, in session: FyreTabSession, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let isThere = await waitUntil { (try? self.script(method, on: id, in: session)) == expected }
        #expect(isThere, comment, sourceLocation: sourceLocation)
    }

    /// What the form has sent, as `name=value` joined with `&`.
    private func send(in session: FyreTabSession) async throws -> String {
        let before = server.requests.withLock { $0.count }
        _ = try script("requestSubmit", on: "form", in: session)
        #expect(await waitUntil { self.server.requests.withLock { $0.count } > before })
        let request = try #require(server.requests.withLock { $0.last })
        return request.formData.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
    }

    /// The edits that the engine has heard of, as the state and whether it is final.
    private func edits(of nodeID: FyreNodeID) -> [(FyreControlState, Bool)] {
        server.inputs.withLock { $0 }.compactMap { event in
            if case .editControl(nodeID, let state, _, let isFinal, _) = event { (state, isFinal) } else { nil }
        }
    }

    private func day(_ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }

    private func resolved(_ color: Color) -> Color.Resolved { color.resolve(in: EnvironmentValues()) }

    /// Changes a read-only control, and says whether it has kept its value. `isReadOnly` has to say the same.
    private func keeps<Value, Seen: Equatable>(_ id: String, changedTo value: Value, seenAs: (Value) -> Seen) throws -> Bool {
        let control = try views(id, Value.self)
        let before = seenAs(control.value)
        control.change(to: value)
        let isKept = seenAs(control.value) == before
        #expect(control.isReadOnly == isKept, "\(id)")
        return isKept
    }

    private func keeps<Value: Equatable>(_ id: String, changedTo value: Value) throws -> Bool {
        try keeps(id, changedTo: value) { $0 }
    }

    private static let every = """
        <Code id="code" name="code" value="a1"/>
        <Code id="byName" name="byName" text="b2"/>
        <Code id="both" name="both" value="no" text="c3"/>
        <Agree id="agree" name="agree" isOn="true"/>
        <Tags id="tags" name="tags" selection='["a","b"]'/>
        <Rating id="rating" name="rating" value="3" min="1" max="5" step="1"/>
        <Day id="day" name="day" selection="2026-12-24"/>
        <Days id="days" name="days" value="2026-12-24, 2026-12-26"/>
        <Tint id="tint" name="tint" selection="#ff0000"/>
        <Price id="price" name="price" range='{"low":10,"high":20}'/>
        <Span id="span" name="span" value='{"low":1,"high":2}'/>
        """

    @Test("Each control starts with what its attribute or the alias `value` says, and the attribute counts first")
    func startValues() async throws {
        let (session, window) = try await open(Self.every, count: 11)
        #expect(try views("code", String.self).value == "a1")
        #expect(try views("byName", String.self).value == "b2")
        #expect(try views("both", String.self).value == "c3")
        #expect(try views("agree", Bool.self).value)
        #expect(try views("tags", [String].self).value == ["a", "b"])
        let rating = try views("rating", Double.self)
        #expect(rating.value == 3 && rating.min == 1 && rating.max == 5 && rating.step == 1)
        #expect(try views("day", Date.self).value == day(24))
        #expect(try views("days", Set<DateComponents>.self).value.compactMap(\.day).sorted() == [24, 26])
        #expect(resolved(try views("tint", Color.self).value) == resolved(Color(.sRGB, red: 1, green: 0, blue: 0)))
        #expect(try views("price", PriceRange?.self).value == PriceRange(low: 10, high: 20))
        #expect(try views("span", PriceRange?.self).value == PriceRange(low: 1, high: 2))
        #expect(try await send(in: session) == """
            code=a1&byName=b2&both=c3&agree=true&tags=a&tags=b&rating=3&day=2026-12-24&days=2026-12-24&days=2026-12-26\
            &tint=#ff0000&price={"low":10,"high":20}&span[low]=1&span[high]=2
            """)
        window.close()
    }

    @Test("What the user chooses goes down to the page once, a script reads it, and the form sends it")
    func changes() async throws {
        let (session, window) = try await open(Self.every, count: 11)
        try views("code", String.self).change(to: "d4")
        try views("agree", Bool.self).change(to: false)
        try views("tags", [String].self).change(to: ["c"])
        try views("day", Date.self).change(to: day(26))
        try views("days", Set<DateComponents>.self).change(to: [DateComponents(year: 2026, month: 12, day: 25)])
        try views("tint", Color.self).change(to: Color(.sRGB, red: 0, green: 0, blue: 1))
        try views("price", PriceRange?.self).change(to: PriceRange(low: 7, high: 8))
        try views("span", PriceRange?.self).change(to: nil)
        #expect(try views("code", String.self).value == "d4")
        #expect(try views("day", Date.self).value == day(26))
        #expect(try views("price", PriceRange?.self).value == PriceRange(low: 7, high: 8))
        #expect(try views("span", PriceRange?.self).value == nil)
        // The last of these edits.
        await answers("value", on: "span", #""""#, in: session)
        #expect(try script("value", on: "code", in: session) == #""d4""#)
        #expect(try script("text", on: "code", in: session) == #""d4""#)
        #expect(try script("checked", on: "agree", in: session) == "false")
        #expect(try script("value", on: "price", in: session) == #""{\"high\":8,\"low\":7}""#)
        #expect(try await send(in: session) == """
            code=d4&byName=b2&both=c3&tags=c&rating=3&day=2026-12-26&days=2026-12-25&tint=#0000ff&price={"high":8,"low":7}
            """)
        window.close()
    }

    @Test("A drag that goes on is not final, and the page hears the same value only once")
    func finalChanges() async throws {
        let (session, window) = try await open(#"<Rating id="rating" name="rating" value="3" max="5"/>"#, count: 1)
        let rating = try views("rating", Double.self)
        let id = try node("rating", in: session).id
        rating.change(to: 3)
        rating.change(to: 4, isFinal: false)
        rating.change(to: 4, isFinal: false)
        // The drag ends where it last was.
        rating.change(to: 4)
        rating.change(to: 4)
        rating.change(to: .nan)
        // Comes after all of these.
        rating.change(to: 5)
        #expect(await waitUntil { self.edits(of: id).last?.0 == .numeric(value: 5, min: nil, max: 5, step: nil) })
        let heard = edits(of: id)
        #expect(heard.map(\.0) == [4, 4, 5].map { .numeric(value: $0, min: nil, max: 5, step: nil) })
        #expect(heard.map(\.1) == [false, true, true])
        window.close()
    }

    @Test("A script sets the value by its name or the alias, and the view gets it")
    func scripts() async throws {
        let (session, window) = try await open(Self.every, count: 11)
        _ = try script("value", ["from value"], on: "code", in: session)
        _ = try script("text", ["from text"], on: "byName", in: session)
        _ = try script("value", ["5"], on: "rating", in: session)
        _ = try script("isOn", ["false"], on: "agree", in: session)
        _ = try script("range", [#"{"low":2,"high":3}"#], on: "price", in: session)
        #expect(await waitUntil { (try? self.views("price", PriceRange?.self).value) == PriceRange(low: 2, high: 3) })
        #expect(try views("code", String.self).value == "from value")
        #expect(try views("byName", String.self).value == "from text")
        #expect(try views("rating", Double.self).value == 5)
        #expect(try views("agree", Bool.self).value == false)
        window.close()
    }

    @Test("A form checks a control, also with what its view says, and resets it")
    func checks() async throws {
        let (session, window) = try await open("""
            <Code id="code" name="code" required="true"/>
            <Rating id="rating" name="rating" value="3"/>
            <Rating id="off" name="off" value="1" disabled="true"/>
            <Code id="fixed" name="fixed" value="f" readonly="true"/>
            <Choice id="list" name="list"/>
            """, count: 5)
        #expect(try script("checkValidity", on: "form", in: session) == "false")
        #expect(try script("validationMessage", on: "code", in: session) != #""""#)
        try views("code", String.self).change(to: "x")
        await answers("checkValidity", on: "form", "true", in: session)

        let rating = try views("rating", Double.self)
        rating.setValidity("Pick more stars.")
        await answers("validationMessage", on: "rating", #""Pick more stars.""#, in: session)
        #expect(try script("checkValidity", on: "form", in: session) == "false")
        _ = try script("requestSubmit", on: "form", in: session)
        rating.setValidity(nil)
        await answers("checkValidity", on: "form", "true", in: session)

        let off = try views("off", Double.self), fixed = try views("fixed", String.self)
        off.setValidity("Never counts.")
        off.change(to: 2)
        fixed.change(to: "g")
        #expect(fixed.isReadOnly && fixed.value == "f" && off.value == 1)
        // What was before this has arrived with it, and counts for nothing.
        rating.change(to: 4)
        await answers("value", on: "rating", #""4""#, in: session)
        #expect(try script("checkValidity", on: "form", in: session) == "true")
        // Nothing has gone out while the form was wrong.
        #expect(server.requests.withLock { $0.isEmpty })

        _ = try script("reset", on: "form", in: session)
        #expect(await waitUntil { rating.value == 3 })
        #expect(try views("code", String.self).value == "")
        try views("code", String.self).change(to: "y")
        await answers("value", on: "code", #""y""#, in: session)
        // A control that is only one with a value sends nothing without it.
        #expect(try await send(in: session) == "code=y&rating=3&fixed=f")
        window.close()
    }

    /// VML 6.5. The client's own controls have the same rules, whatever an element of the same type does.
    @Test("With `readonly`, the user cannot change a text, a date or a value of the app, and can change all else")
    func readOnly() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-controls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "notes.txt")
        try Data("Some notes".utf8).write(to: file)

        let (session, window) = try await open("""
            <Code id="code" name="code" value="a" readonly="true"/>
            <Agree id="agree" name="agree" value="false" readonly="true"/>
            <Tags id="tags" name="tags" value='["a"]' readonly="true"/>
            <Rating id="rating" name="rating" value="3" readonly="true"/>
            <Day id="day" name="day" value="2026-12-24" readonly="true"/>
            <Days id="days" name="days" value="2026-12-24" readonly="true"/>
            <Tint id="tint" name="tint" value="#ff0000" readonly="true"/>
            <Photo id="photo" name="photo" readonly="true"/>
            <Price id="price" name="price" value='{"low":10,"high":20}' readonly="true"/>
            """, count: 9)
        #expect(try keeps("code", changedTo: "b"))
        #expect(try keeps("day", changedTo: day(26)))
        #expect(try keeps("price", changedTo: PriceRange?.some(PriceRange(low: 7, high: 8))))
        #expect(try !keeps("agree", changedTo: true))
        #expect(try !keeps("tags", changedTo: ["c"]))
        #expect(try !keeps("rating", changedTo: 4.0))
        #expect(try !keeps("days", changedTo: Set([DateComponents(year: 2026, month: 12, day: 25)])))
        #expect(try !keeps("tint", changedTo: Color(.sRGB, red: 0, green: 0, blue: 1), seenAs: resolved))
        #expect(try !keeps("photo", changedTo: [file]))
        // The last of the changes.
        #expect(await waitUntil { (try? self.script("files", on: "photo", in: session))?.contains("notes.txt") == true })
        #expect(try await send(in: session) == """
            code=a&agree=true&tags=c&rating=4&day=2026-12-24&days=2026-12-25&tint=#0000ff&photo=notes.txt\
            &price={"low":10,"high":20}
            """)
        window.close()
    }

    @Test("A text control says what the user has selected, in UTF-16 as a browser, and submits its form")
    func text() async throws {
        // Without a button: on a TV, Return is the way out of a field, and presses none.
        let (session, window) = try await open(#"<Code id="code" name="code"/>"#, count: 1)
        let code = try views("code", String.self)
        let id = try node("code", in: session).id
        let typed = "👋 hello"
        code.change(to: typed, selection: typed.range(of: "ll"))
        #expect(await waitUntil { !self.edits(of: id).isEmpty })
        #expect(edits(of: id).map(\.0) == [.text(value: typed, selectionStart: 5, selectionEnd: 7)])
        #expect(edits(of: id).map(\.1) == [false])
        code.submit()
        #expect(await waitUntil { !self.server.requests.withLock { $0.isEmpty } })
        #expect(server.requests.withLock { $0.first?.formData.map { "\($0.name)=\($0.value ?? "")" } } == ["code=\(typed)"])
        #expect(await waitUntil { self.edits(of: id).map(\.1) == [false, true] })
        window.close()
    }

    @Test("A value that the type of the app cannot read counts as none, and the author reads why")
    func unreadable() async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (session, window) = try await open("""
            <Price id="price" name="price" value='{"low":"cheap"}'/>
            <Span id="span" name="span" value='{"low":1}'/>
            """, count: 2)
        #expect(try views("price", PriceRange?.self).value == nil)
        #expect(await waitUntil { events.count >= 2 })
        #expect(events.map(\.code) == ["FYRE-ATTR-001", "FYRE-ATTR-001"])
        #expect(events.contains { $0.message.contains("<Price> has a value that is no PriceRange") })
        #expect(await waitUntil { (try? self.script("value", on: "price", in: session)) == #""""# })
        #expect(try await send(in: session) == "price=")
        window.close()
    }

    @Test("A control for files sends what its view has chosen, also without a dialog for files", arguments: [true, false])
    func files(hasFilePicker: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-controls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "notes.txt")
        try Data("Some notes".utf8).write(to: file)

        host.registerRoute("/upload", vml: """
        <WebForm id="form" action="/send" method="post" enctype="multipart/form-data"><Photo id="photo" name="photo"/></WebForm>
        """)
        host.registerDynamicRoute("/send") { [server] request in
            server.requests.withLock { $0.append(request) }
            return .vml("<Text>Thanks</Text>")
        }
        let registry = registry
        // As on an Apple TV, where no dialog for files exists.
        if !hasFilePicker { registry.unregisterCapability(id: FyreCapabilityID.filePicker) }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/upload"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 480, height: 240))
        #expect(await waitUntil { window.hasAppeared && self.views.count == 1 })
        let photo = try views("photo", [URL].self)
        #expect(photo.value == [])
        photo.change(to: [file])
        #expect(photo.value == [file])
        #expect(await waitUntil { (try? self.script("files", on: "photo", in: session))?.contains("notes.txt") == true })
        _ = try script("requestSubmit", on: "form", in: session)
        #expect(await waitUntil { !self.server.requests.withLock { $0.isEmpty } })
        let body = String(decoding: try #require(server.requests.withLock { $0.first }).body, as: UTF8.self)
        #expect(body.contains(#"name="photo"; filename="notes.txt""#) && body.contains("Some notes"), "\(body)")
        window.close()
    }

    @Test("A control for files has the files of the page: what a script leaves of them, and none after a reset")
    func filesOfThePage() async throws {
        struct Record: Codable {
            let id, name, type: String
            let size: Int
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-controls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appending(path: "notes.txt"), list = folder.appending(path: "list.txt")
        try Data("Some notes".utf8).write(to: notes)
        try Data("A list".utf8).write(to: list)

        let (session, window) = try await open("""
            <Photo id="photo" name="photo"/>
            <Button id="start" type="reset">Start Again</Button>
            """, count: 1)
        let photo = try views("photo", [URL].self)
        photo.change(to: [notes, list])
        #expect(photo.value == [notes, list])
        #expect(await waitUntil { (try? self.script("files", on: "photo", in: session))?.contains("list.txt") == true })

        let records = try JSONDecoder().decode([Record].self, from: Data(script("files", on: "photo", in: session).utf8))
        let rest = String(decoding: try JSONEncoder().encode(records.suffix(1)), as: UTF8.self)
        _ = try script("files", [rest], on: "photo", in: session)
        #expect(await waitUntil { photo.value == [list] })

        _ = try script("click", on: "start", in: session)
        #expect(await waitUntil { photo.value == [] })

        photo.change(to: [notes])
        #expect(photo.value == [notes])
        #expect(await waitUntil { (try? self.script("files", on: "photo", in: session))?.contains("notes.txt") == true })
        _ = try script("reset", on: "form", in: session)
        #expect(await waitUntil { photo.value == [] })
        #expect(try await send(in: session) == "photo=")
        window.close()
    }

    @Test("The manifest has what the base gives to each control")
    func manifest() async throws {
        let (_, window) = try await open(Self.every, count: 11)
        let manifest = try #require(await host.queryDialectManifest())
        let elements = Dictionary(manifest.elements.map { ($0.tagName, $0) }) { first, _ in first }
        let roles = [
            "Code": "textbox", "Agree": "switch", "Tags": "listbox", "Rating": "slider", "Day": "textbox", "Days": "grid",
            "Tint": "button", "Photo": "button", "Price": "group",
        ]
        for (name, role) in roles {
            let element = try #require(elements[name], "\(name)")
            #expect(element.formRole == .control && element.defaultAriaRole == role, "\(name)")
            #expect(element.valueAttributes.isEmpty && element.jsProperties.first == "value", "\(name)")
            #expect(["input", "change", "focus", "blur"].allSatisfy(element.dispatchedEvents.contains), "\(name)")
        }
        #expect(elements["Code"]?.dispatchedEvents.contains("submit") == true)
        #expect(elements["Code"]?.jsMethods == ["focus", "blur"])
        #expect(elements["Agree"]?.jsProperties == ["value", "checked", "isOn"])
        #expect(elements["Rating"]?.stepAttributes == ["step"])
        #expect(elements["Day"]?.maxAttributes == ["max"] && elements["Day"]?.stepAttributes == [])
        #expect(elements["Choice"]?.formRoleAttributes == ["value", "selection"])
        window.close()
    }
}
#endif
