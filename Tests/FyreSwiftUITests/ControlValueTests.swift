#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine reads the value of a control from the attributes that the registry names, and the view shows that value.
@MainActor
@Suite("Values of controls", .oneAtATime)
struct ControlValueTests {
    @Test("The engine learns where the value of each built-in control is")
    func builtInControls() {
        func number(_ tagName: String, _ range: ClosedRange<Int>? = nil) -> FyreElementDefinitionSpec {
            FyreElementDefinitionSpec(
                tagName: tagName,
                formRole: .control,
                controlStateSchema: .numeric,
                valueAttributes: ["value"],
                // `in` holds the whole range, as in SwiftUI.
                minAttributes: ["min", "lowerBound", "in"],
                maxAttributes: ["max", "upperBound", "in"],
                stepAttributes: ["step"],
                defaultMin: range.map { "\($0.lowerBound)" },
                defaultMax: range.map { "\($0.upperBound)" }
            )
        }
        func control(_ tagName: String, _ schema: FyreControlStateSchema, _ attributes: String...) -> FyreElementDefinitionSpec {
            FyreElementDefinitionSpec(
                tagName: tagName,
                // What is open is no value of a form.
                formRole: ["DisclosureGroup", "Section", "TabView"].contains(tagName) ? .none : .control,
                controlStateSchema: schema,
                valueAttributes: attributes,
                // `isOn` and `isExpanded` have to say it.
                presenceAttributes: attributes.filter { $0 == "checked" },
                // Without a value, these are open, black, and today. All others are closed, off or empty.
                defaultValue: ["Section": "true", "ColorPicker": "#000000", "DatePicker": "now"][tagName],
                valueIsSecret: tagName == "SecureField",
                minAttributes: tagName == "DatePicker" ? ["start", "min"] : [],
                maxAttributes: tagName == "DatePicker" ? ["end", "max"] : []
            )
        }
        let expected = [
            control("ColorPicker", .color, "selection", "value", "color"),
            control("DatePicker", .date, "selection", "value", "date"),
            control("DisclosureGroup", .checked, "isExpanded"),
            control("List", .selection, "selection"),
            control("Picker", .selection, "selection", "value"),
            control("Section", .checked, "isExpanded"),
            control("SecureField", .text, "value", "text"),
            number("Slider", 0...1),
            number("Stepper"),
            control("TabView", .selection, "selection"),
            control("Table", .selection, "selection"),
            control("TextEditor", .text, "value", "text"),
            control("TextField", .text, "value", "text"),
            control("Toggle", .checked, "isOn", "checked"),
        ]
        let elements = FyreDialectManifest.standard.elements
        let controls = elements.filter { $0.controlStateSchema != .none || !$0.valueAttributes.isEmpty }.map {
            FyreElementDefinitionSpec(
                tagName: $0.tagName,
                formRole: $0.formRole,
                controlStateSchema: $0.controlStateSchema,
                valueAttributes: $0.valueAttributes,
                presenceAttributes: $0.presenceAttributes,
                defaultValue: $0.defaultValue,
                valueIsSecret: $0.valueIsSecret,
                minAttributes: $0.minAttributes,
                maxAttributes: $0.maxAttributes,
                stepAttributes: $0.stepAttributes,
                defaultMin: $0.defaultMin,
                defaultMax: $0.defaultMax
            )
        }
        #expect(controls == expected)
    }

    @Test("A script finds the value of each built-in control under the name of its first attribute")
    func scriptProperties() {
        for element in FyreDialectManifest.standard.elements {
            guard let name = element.valueAttributes.first else { continue }
            #expect(element.jsProperties.contains(name), "\(element.tagName)")
        }
    }

    @Test("Stylesheets know what an attribute says about a control", arguments: [
        ("<TextField required='true' />", ["invalid"]),
        ("<TextField required='true' value='Ada' />", []),
        ("<TextField prompt='Name' />", ["placeholder-shown"]),
        ("<TextField prompt='Name' value='Ada' />", []),
        ("<SecureField prompt='Password' required='true' />", ["invalid", "placeholder-shown"]),
        ("<TextEditor required='true' />", ["invalid"]),
        ("<Toggle required='true' />", ["invalid"]),
        ("<Toggle required='true' isOn='true' />", ["checked"]),
        ("<Toggle checked='' />", ["checked"]),
        ("<Section />", ["checked"]),
        ("<Section isExpanded='false' />", []),
        ("<DisclosureGroup />", []),
        ("<Picker required='true' />", ["invalid"]),
        ("<Picker required='true' selection='a' />", []),
        ("<List required='true' />", ["invalid"]),
        ("<Table required='true' />", ["invalid"]),
    ])
    func states(vml: String, expected: [String]) async throws {
        let host = LocalVMLMockHost()
        let selectors = ["invalid": "bold()", "placeholder-shown": "italic()", "checked": "underline()"]
        let rules = selectors.map { ":\($0) { \($1); }" }.joined(separator: " ")
        host.registerRoute("/", vml: """
        <vml><head><style type="text/swiftui+vss">\(rules)</style></head><body>\(vml)</body></vml>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let control = try #require(session.store.root?.all { $0.tagName == "body" }.first?.children.first)
        #expect(Set(control.resolvedStyleStatements ?? []) == Set(expected.compactMap { selectors[$0] }))
        await engine.shutdown()
    }

    @Test("A list and a table show every row that the page selects", arguments: ["List", "Table"], [
        #"selectionMode="multiple" selection="b,c""#,
        #"selectionMode=".multiple" selection="b, c""#,
        #"allowsMultipleSelection="true" selection="b,c""#,
        #"selectionMode="multiple" selection='["b", "c"]'"#,
        #"selection='["b", "c"]'"#,
    ])
    func severalRows(tagName: String, attributes: String) async throws {
        let rows = ["a", "b", "c"].map {
            tagName == "List" ? "<Text id='\($0)'>\($0)</Text>" : "<TableRow id='\($0)'><Text>\($0)</Text></TableRow>"
        }.joined()
        let column = tagName == "List" ? "" : "<TableColumn title='Name' />"
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<\(tagName) \(attributes)>\(column)\(rows)</\(tagName)>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 300))
        #expect(await waitUntil {
            window.layout()
            return window.tableView?.selectedRowIndexes == [1, 2]
        })
        window.close()
        await engine.shutdown()
    }

    enum Control: CaseIterable {
        case list, table, section, disclosureGroup, tabView

        var vml: String {
            let texts = ["a", "b", "c"].map { "<Text id='\($0)'>\($0)</Text>" }.joined()
            let rows = ["a", "b", "c"].map { "<TableRow id='\($0)'><Text>\($0)</Text></TableRow>" }.joined()
            let tabs = ["a", "b", "c"].map { "<Tab title='\($0)' value='\($0)'><Text>\($0)</Text></Tab>" }.joined()
            return switch self {
            case .list: "<List id='it' selection='b'>\(texts)</List>"
            case .table: "<Table id='it' selection='b'><TableColumn title='Name' />\(rows)</Table>"
            case .section: """
                <List style='listStyle(.sidebar)'>
                    <Section id='it' isExpanded='true'><Text template='header'>Title</Text>\(texts)</Section>
                </List>
                """
            case .disclosureGroup: """
                <List><DisclosureGroup id='it' isExpanded='true'><Text template='label'>Title</Text>\(texts)</DisclosureGroup></List>
                """
            case .tabView: "<TabView id='it' selection='b'>\(tabs)</TabView>"
            }
        }

        /// What the user chooses.
        var edit: FyreControlState {
            switch self {
            case .list, .table, .tabView: .selection(values: ["a"])
            case .section, .disclosureGroup: .checked(false)
            }
        }

        /// What the page says after that. A page that opens a group again has heard before that it is closed.
        var changes: [(attribute: String, value: String)] {
            switch self {
            case .list, .table, .tabView: [("selection", "c")]
            case .section, .disclosureGroup: [("isExpanded", "false"), ("isExpanded", "true")]
            }
        }

        /// What shows at first, after the user's edit, and after the change of the page.
        var shown: [Int] {
            switch self {
            case .list, .table, .tabView: [1, 0, 2]
            case .section, .disclosureGroup: [4, 1, 4]
            }
        }

        /// The number of the row or tab that is selected, or how many rows there are.
        @MainActor
        func shows(in window: HostedWindow<FyreView>, _ session: FyreTabSession) -> Int? {
            window.layout()
            if self == .tabView {
                let texts = session.store.root?.all { $0.tagName == "Text" } ?? []
                return texts.firstIndex { session.geometry.isRendered($0.id) }
            }
            return self == .list || self == .table ? window.tableView?.selectedRow : window.tableView?.numberOfRows
        }
    }

    @Test("A control shows what the page says, also after the user has changed it", arguments: Control.allCases)
    func followsPage(control: Control) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: control.vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 300))
        #expect(await waitUntil { control.shows(in: window, session) == control.shown[0] })

        let node = try #require(session.store.root?.all { $0.explicitID == "it" }.first)
        session.editControl(node.id, state: control.edit)
        #expect(await waitUntil { control.shows(in: window, session) == control.shown[1] })
        #expect(node.controlState == control.edit)

        for (attribute, value) in control.changes {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: attribute, value: value)])
        }
        #expect(await waitUntil { control.shows(in: window, session) == control.shown[2] })
        window.close()
        await engine.shutdown()
    }

    @Test("A color picker shows every color of CSS, and gives the page the one that the user picks", arguments: [
        ("selection='rebeccapurple'", [102, 51, 153, 255], [26, 43, 60, 255], "#1a2b3c"),
        ("selection='hsl(120 100% 25% / 40%)'", [0, 128, 0, 102], [255, 128, 0, 102], "color(srgb 1 0.501961 0 / 0.4)"),
        ("selection='#ff000080' supportsOpacity='false'", [255, 0, 0, 255], [0, 0, 255, 255], "#0000ff"),
        ("", [0, 0, 0, 255], [255, 255, 255, 0], "color(srgb 1 1 1 / 0)"),
    ])
    func colors(attributes: String, shown: [CGFloat], picked: [CGFloat], result: String) async throws {
        let page = try await ControlPage("<ColorPicker \(attributes) />")
        let color = try #require(page.view(NSColorWell.self)?.color.usingColorSpace(.sRGB))
        let channels = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        #expect(channels.map { ($0 * 255).rounded() } == shown)

        let new = picked.map { $0 / 255 }
        try page.use(NSColorWell.self) { $0.color = NSColor(srgbRed: new[0], green: new[1], blue: new[2], alpha: new[3]) }
        #expect(page.node.controlState == .color(cssValue: result))
        #expect(await page.value() == .color(cssValue: result))
        await page.close()
    }

    @Test("The engine reads the value of an element that only this app has")
    func controlOfApp() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                controlStateSchema: .numeric, valueAttributes: ["stars", "value"], maxAttributes: ["max"]
            )
        ) { _ in SwiftUI.Text("Stars") }
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<StarRating value='1' stars='4' max='5' />")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })
        let node = try #require(session.store.root?.all { $0.tagName == "StarRating" }.first)
        #expect(node.controlState == .numeric(value: 4, min: nil, max: 5, step: nil))

        host.emitOps(tabID: session.id, ops: [.removeAttribute(nodeID: node.id, name: "stars")])
        #expect(await waitUntil { node.controlState == .numeric(value: 1, min: nil, max: 5, step: nil) })
        await engine.shutdown()
    }

    @Test("The author hears of a value that the engine cannot read, and only once", arguments: [
        ("<Slider value='much' />", "value"),
        ("<Slider min='-inf' />", "min"),
        ("<Slider upperBound='NaN' />", "upperBound"),
        ("<Stepper step='0x1p2' />", "step"),
        ("<Toggle isOn='yes' />", "isOn"),
        ("<Toggle checked='yes' />", "checked"),
        ("<DisclosureGroup isExpanded='' />", "isExpanded"),
        ("<List><Section isExpanded='no'><Text>A</Text></Section></List>", "isExpanded"),
        ("<DatePicker selection='tomorrow' />", "selection"),
        ("<ColorPicker selection='ff5500' />", "selection"),
        ("<ColorPicker selection='system-red' />", "selection"),
        ("<Slider value='1' min='0' max='2' step='0.5' />", nil),
        ("<Toggle checked='' />", nil),
        ("<Toggle isOn='false' checked='yes' />", nil),
        ("<List selection='[draft]'><Text id='[draft]'>A</Text></List>", nil),
    ])
    func wrongValues(vml: String, attribute: String?) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: vml)
        let engine = FyreEngine(host: host)
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append("\($0.code) \($0.message)") }
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 300))
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        window.layout()
        // A diagnostic from a view's body arrives in a task of its own.
        await Task { @MainActor in }.value
        FyreDiagnostics.removeObserver(observer)
        #expect(messages.count == (attribute == nil ? 0 : 1), "\(messages)")
        #expect(messages.allSatisfy { $0.hasPrefix("FYRE-CONSOLE-001") && $0.contains("\(attribute ?? "")=") })
        #expect(session.debugDiagnostics.count == messages.count)
        window.close()
        await engine.shutdown()
    }
}

private extension HostedWindow {
    var tableView: NSTableView? { view(NSTableView.self) }
}
#endif
