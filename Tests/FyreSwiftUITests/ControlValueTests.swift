#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine reads the value of a control from the attributes that the registry names, and the view shows that value.
@MainActor
@Suite("Values of controls", .oneAtATime)
struct ControlValueTests {
    @Test("The engine learns where the value of each built-in control is")
    func builtInControls() {
        func control(_ tagName: String, _ schema: FyreControlStateSchema, _ alias: String = "") -> FyreElementDefinitionSpec {
            let isDate = [.date, .multiDate].contains(schema), isNumber = schema == .numeric
            return FyreElementDefinitionSpec(
                tagName: tagName,
                formRole: .control,
                // Without a selection, a list or a table only arranges its rows.
                formRoleAttributes: ["List", "Table"].contains(tagName) ? ["value", "selection"] : [],
                controlStateSchema: schema,
                valueAlias: alias,
                // Without a value, these are black and today. All others are off or empty.
                defaultValue: ["ColorPicker": "#000000", "DatePicker": "now"][tagName],
                valueIsSecret: tagName == "SecureField",
                minAttributes: isDate || isNumber ? ["min"] : [],
                maxAttributes: isDate || isNumber ? ["max"] : [],
                stepAttributes: isNumber ? ["step"] : [],
                defaultMin: tagName == "Slider" ? "0" : nil,
                defaultMax: tagName == "Slider" ? "1" : nil
            )
        }
        /// What is open or shown is no value of a form.
        func state(_ tagName: String, _ schema: FyreControlStateSchema, _ attribute: String) -> FyreElementDefinitionSpec {
            FyreElementDefinitionSpec(
                tagName: tagName, controlStateSchema: schema, valueAttributes: [attribute],
                defaultValue: tagName == "Section" ? "true" : nil
            )
        }
        let expected = [
            control("ColorPicker", .color, "selection"),
            control("DatePicker", .date, "selection"),
            state("DisclosureGroup", .checked, "isExpanded"),
            control("List", .selection, "selection"),
            control("PhotosPicker", .files),
            control("Picker", .selection, "selection"),
            state("Section", .checked, "isExpanded"),
            control("SecureField", .text, "text"),
            control("Slider", .numeric),
            control("Stepper", .numeric),
            state("TabView", .selection, "selection"),
            control("Table", .selection, "selection"),
            control("TextEditor", .text, "text"),
            control("TextField", .text, "text"),
            control("Toggle", .checked, "isOn"),
        ]
        let elements = FyreDialectManifest.standard.elements
        let controls = elements.filter { $0.controlStateSchema != .none || !$0.valueAttributes.isEmpty }.map {
            FyreElementDefinitionSpec(
                tagName: $0.tagName,
                formRole: $0.formRole,
                formRoleAttributes: $0.formRoleAttributes,
                controlStateSchema: $0.controlStateSchema,
                valueAlias: $0.valueAlias,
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

    @Test("A script finds the value of each built-in control in `value` and under its alias")
    func scriptProperties() {
        for element in FyreDialectManifest.standard.elements {
            let names = element.formRole == .control
                ? ["value"] + (element.valueAlias.isEmpty ? [] : [element.valueAlias])
                : Array(element.valueAttributes.prefix(1))
            #expect(names.allSatisfy(element.jsProperties.contains), "\(element.tagName)")
        }
    }

    @Test("Stylesheets know what an attribute says about a control", arguments: [
        ("<TextField required='true' />", ["invalid"]),
        ("<TextField required='true' value='Ada' />", []),
        ("<TextField required='true' text='Ada' />", []),
        ("<TextField prompt='Name' />", ["placeholder-shown"]),
        ("<TextField prompt='Name' value='Ada' />", []),
        ("<SecureField prompt='Password' required='true' />", ["invalid", "placeholder-shown"]),
        ("<TextEditor required='true' />", ["invalid"]),
        ("<Toggle required='true' />", ["invalid"]),
        ("<Toggle required='true' isOn='true' />", ["checked"]),
        ("<Toggle value='true' />", ["checked"]),
        // SwiftUI has no `checked`, so it says nothing.
        ("<Toggle checked='' />", []),
        ("<Section />", ["checked"]),
        ("<Section isExpanded='false' />", []),
        ("<DisclosureGroup />", []),
        ("<Picker required='true' />", ["invalid"]),
        ("<Picker required='true' selection='a' />", []),
        ("<List selection='' required='true' />", ["invalid"]),
        ("<List value='' required='true' />", ["invalid"]),
        ("<Table selection='' required='true' />", ["invalid"]),
        // Without a selection, it only arranges its rows, and is no control.
        ("<List required='true' />", []),
        ("<Table required='true' />", []),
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
        #"selection='["b", "c"]'"#,
        #"selection=' [ "b" , "c" ] '"#,
        #"value='["b", "c"]'"#,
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

    @Test("What stands in selection says whether the user can select one row or several", arguments: ["List", "Table"], [
        (#"selection="""#, false), (#"selection="b""#, false), (#"selection='[]'"#, true), (#"selection='["b"]'"#, true),
        // `selection` counts before its alias.
        (#"selection='[]' value="b""#, true), (#"selection="b" value='[]'"#, false), (#"value='[]'"#, true),
    ])
    func oneOrSeveralRows(tagName: String, selection: (attribute: String, isSeveral: Bool)) async throws {
        let row = tagName == "List" ? "<Text id='b'>b</Text>" : "<TableRow id='b'><Text>b</Text></TableRow>"
        let column = tagName == "List" ? "" : "<TableColumn title='Name' />"
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<\(tagName) \(selection.attribute)>\(column)\(row)</\(tagName)>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 300))
        #expect(await waitUntil {
            window.layout()
            return window.tableView?.allowsMultipleSelection == selection.isSeveral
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

    @Test("The value of a choice is its `tag`, or else its text, and no style changes that")
    func choices() async throws {
        let page = try await ControlPage("""
        <Picker selection="Big dog" style="pickerStyle(.segmented)">
            <Text tag="a" style="tag('x')">Ant</Text>
            <Text style="tag('y')">
                Big
                dog
            </Text>
            <Group><Text id="c" value="v">Cat<Text hidden="true">s</Text></Text></Group>
            <Text tag="">None</Text>
        </Picker>
        """)
        #expect(page.view(NSSegmentedControl.self)?.selectedSegment == 1)
        for (index, value) in ["a", "Cat", "", "Big dog"].enumerated() {
            try page.use(NSSegmentedControl.self) { $0.selectedSegment = [0, 2, 3, 1][index] }
            #expect(await page.value() == .selection(values: [value]))
        }
        await page.close()
    }

    @Test("Without a selection, a picker only shows a choice with an empty `tag`", arguments: [
        ("<Text>Ant</Text><Image systemName='star' />", -1), ("<Text>Ant</Text><Text tag=''>None</Text>", 1),
    ])
    func noChoice(choices: String, selected: Int) async throws {
        let page = try await ControlPage("<Picker selection='' style='pickerStyle(.segmented)'>\(choices)</Picker>")
        #expect(page.view(NSSegmentedControl.self)?.selectedSegment == selected)
        await page.close()
    }

    @Test("The page gets the selected rows in their order, by their `tag` or else their `id`", arguments: [
        """
        <List selection="[]">
            <Text id="z">1</Text>
            <Section><Text id="y" tag="m">2</Text><Group><Text id="b" style="tag('x')">3</Text></Group></Section>
            <Text id="a">4</Text>
        </List>
        """,
        """
        <Table selection="[]">
            <TableColumn title="Name" />
            <TableRow id="z"><Text>1</Text></TableRow>
            <Group><TableRow id="y" tag="m"><Text>2</Text></TableRow><TableRow id="b"><Text>3</Text></TableRow></Group>
            <TableRow id="a"><Text>4</Text></TableRow>
        </Table>
        """,
    ])
    func orderOfRows(vml: String) async throws {
        let page = try await ControlPage(vml)
        let table = try #require(page.view(NSTableView.self))
        #expect(await waitUntil { table.numberOfRows >= 4 })
        table.selectAll(nil)
        let all = FyreControlState.selection(values: ["z", "m", "b", "a"])
        #expect(await waitUntil { page.node.controlState == all }, "\(page.node.controlState)")
        #expect(await page.value() == all)

        // The page can say it in any order.
        page.set("selection", #"["a", "m"]"#)
        #expect(await waitUntil { table.selectedRowIndexes.count == 2 })
        await page.close()
    }

    @Test("A row that has no `tag` and no `id` cannot be selected, because the page has no name for it", arguments: [
        "<List selection='a'><Text id='a'>1</Text><Text>2</Text></List>",
        """
        <Table selection='a'>
            <TableColumn title='Name' /><TableRow id='a'><Text>1</Text></TableRow><TableRow><Text>2</Text></TableRow>
        </Table>
        """,
    ])
    func rowWithoutName(vml: String) async throws {
        let page = try await ControlPage(vml)
        let table = try #require(page.view(NSOutlineView.self))
        #expect(await waitUntil { table.selectedRowIndexes == [0] })
        let row = try #require(table.item(atRow: 1))
        // A `Table` says beforehand that a row cannot be selected. A `List` only does not take it.
        if table.delegate?.outlineView?(table, shouldSelectItem: row) != false {
            table.selectRowIndexes([1], byExtendingSelection: false)
            _ = await waitUntilStill { page.heard.count }
        }
        #expect(page.node.outboundEditRevision == 0 && page.node.controlState == .selection(values: ["a"]))
        await page.close()
    }

    /// As in an app, a look that leaves something out changes the value, for example `.url` with the query of an address:
    /// SwiftUI reads its own text again as soon as the user clicks into the field.
    @Test("A field with a format shows the look of the value, and gives the page the value", arguments: [
        ("percent", "0.25", "25%", "50%", "0.5"),
        ("percent", "0.125", "12.5%", "7.25%", "0.0725"),
        ("number", "1234.5", "1,234.5", "2,000.25", "2000.25"),
        ("number", "3", "3", "4", "4"),
        ("currency", "19.9", "€19.90", "€1,000.50", "1000.5"),
        ("dateTime", "2026-12-24T18:30", "12/24/2026, 6:30\u{202F}PM", "12/25/2026, 7:45 AM", "2026-12-25T07:45"),
        ("iso8601", "2026-12-24T18:30", "2026-12-24T17:30:00Z", "2026-12-25T06:45:00Z", "2026-12-25T07:45"),
        ("url", "https://a.example/b", "https://a.example/b", "https://d.example/e", "https://d.example/e"),
        ("name", "Ada Lovelace", "Ada Lovelace", "Grace Hopper", "Grace Hopper"),
    ])
    func formats(format: String, value: String, look: String, typed: String, result: String) async throws {
        let page = try await ControlPage("<TextField format='\(format)' currencyCode='EUR' value='\(value)' />") {
            $0.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        }
        #expect(page.view(NSTextField.self)?.stringValue == look)
        try await page.edit().insertText(typed, replacementRange: NSRange(location: 0, length: look.utf16.count))
        page.window.window.makeFirstResponder(nil)
        #expect(await waitUntil { page.node.typedText == result }, "\(page.node.typedText)")
        #expect(await page.value() == .text(value: result))
        await page.close()
    }

    @Test("A field for a number shows it as the user writes it, and gives the page `1234.5`", arguments: [
        ("de_DE", "1234,5", ["-", "-7", "-7,", "-7,2", "-7,25"], ["-", "-7", "-7", "-7.2", "-7.25"]),
        ("en_US", "1234.5", ["0", "0.", "0.5", "0.50"], ["0", "0", "0.5", "0.50"]),
        // People also write the number of the other language. A text is not made into a number that nobody has typed.
        ("de_DE", "1234,5", ["1.5", "1.234,5", "1,5 kg"], ["1.5", "1.234,5", "1,5 kg"]),
        ("ar_EG", "\u{0661}\u{0662}\u{0663}\u{0664}\u{066B}\u{0665}", ["\u{0667}\u{066B}\u{0665}"], ["7.5"]),
    ])
    func numbers(locale: String, look: String, typed: [String], values: [String]) async throws {
        let page = try await ControlPage("<TextField type='number' value='1234.5' />") {
            $0.locale = Locale(identifier: locale)
        }
        #expect(page.view(NSTextField.self)?.stringValue == look)
        let editor = try await page.edit()
        for (text, value) in zip(typed, values) {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            #expect(await waitUntil { page.node.typedText == value }, "\(text): \(page.node.typedText)")
            // It has no positions, because they are others in the value.
            #expect(await page.value() == .text(value: value))
            page.window.layout()
            #expect(editor.string == text)
        }
        // What the page sets itself always shows.
        page.set("value", "0.25")
        let shown = look.contains(",") ? "0,25" : look.contains(".") ? "0.25" : "\u{0660}\u{066B}\u{0662}\u{0665}"
        #expect(await waitUntil { editor.string == shown }, "\(editor.string)")
        await page.close()
    }

    @Test("A text takes no more characters than `maxlength`", arguments: ["TextField", "SecureField", "TextEditor"])
    func maxLength(control: String) async throws {
        let page = try await ControlPage("<\(control) maxlength='5' value='Ada' />")
        let editor = try await page.edit()
        func replace(_ range: Range<Int>, with text: String, _ result: String, cursor: Int) async {
            editor.setSelectedRange(NSRange(range))
            // Once the cursor was at the end here (#487). The message then says every position that it has had.
            let trail = CursorTrail(editor)
            editor.insertText(text, replacementRange: Self.atTheCursor)
            #expect(await waitUntil { editor.string == result && page.node.typedText == result }, "\(text): \(editor.string)")
            // SwiftUI has no way to put the cursor of a `SecureField` anywhere.
            if control != "SecureField" {
                #expect(editor.selectedRange() == NSRange(location: cursor, length: 0), "\(text): \(trail.story)")
            }
            trail.stop()
        }
        await replace(3..<3, with: "!", "Ada!", cursor: 4)
        // As in a browser, only what comes from the clipboard gets shorter, and not the text behind it.
        await replace(0..<0, with: "<<<", "<Ada!", cursor: 1)
        await replace(5..<5, with: "x", "<Ada!", cursor: 5)
        await replace(2..<2, with: "x", "<Ada!", cursor: 2)
        await replace(4..<5, with: "", "<Ada", cursor: 4)
        // This sign counts twice, as in a script.
        await replace(4..<4, with: "\u{1F600}", "<Ada", cursor: 4)
        #expect(await page.value() == .text(value: "<Ada", selectionStart: 4, selectionEnd: 4) || control == "SecureField")

        // The page can write more, and the user can take something away from it.
        page.set("value", "Ada Lovelace")
        #expect(await waitUntil { editor.string == "Ada Lovelace" })
        await replace(0..<0, with: "x", "Ada Lovelace", cursor: 0)
        await replace(3..<4, with: "", "AdaLovelace", cursor: 3)
        await page.close()
    }

    @Test("`maxlength` cuts a word of an input method only when it is finished", arguments: ["TextField", "TextEditor"], [
        "日本", "にほん",
    ])
    func maxLengthOfWord(control: String, finished: String) async throws {
        let page = try await ControlPage("<\(control) maxlength='5' value='abcd' />")
        let editor = try await page.edit()
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        for word in ["に", "にほん"] {
            compose(word, in: editor)
            #expect(await waitUntil { page.node.typedText == "abcd\(word)" }, "\(page.node.typedText)")
            page.window.layout()
            #expect(editor.string == "abcd\(word)" && editor.hasMarkedText())
        }
        editor.insertText(finished, replacementRange: Self.atTheCursor)
        let result = "abcd\(finished.prefix(1))"
        #expect(await waitUntil { editor.string == result && page.node.typedText == result }, "\(editor.string)")
        #expect(await page.value() == .text(value: result, selectionStart: 5, selectionEnd: 5))
        await page.close()
    }

    /// Where the word is, or else the cursor.
    private static let atTheCursor = NSRange(location: NSNotFound, length: 0)

    /// Shows a word that an input method has not finished yet.
    private func compose(_ word: String, in editor: NSTextView) {
        let end = NSRange(location: word.utf16.count, length: 0)
        editor.setMarkedText(word, selectedRange: end, replacementRange: Self.atTheCursor)
    }

    @Test("With `readonly`, the user can select a text, but not change it", arguments: ["TextField", "SecureField", "TextEditor"])
    func readOnlyText(control: String) async throws {
        let page = try await ControlPage("<\(control) readonly='true' value='Ada' />")
        let editor = try await page.edit()
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        #expect(editor.selectedRange() == NSRange(location: 1, length: 2))
        for text in ["x", ""] {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: 1))
            #expect(await waitUntil { editor.string == "Ada" }, "\(editor.string)")
        }
        if control != "SecureField" {
            compose("に", in: editor)
            page.window.layout()
            editor.insertText("に", replacementRange: Self.atTheCursor)
            #expect(await waitUntil { editor.string == "Ada" }, "\(editor.string)")
        }
        #expect(page.node.outboundEditRevision == 0)
        #expect(!page.heard.contains { if case .ime = $0 { true } else { false } })

        page.set("readonly", "false")
        #expect(await waitUntil { page.node.attributes["readonly"] == "false" })
        editor.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        #expect(await waitUntil { page.node.typedText == "Ada!" })
        await page.close()
    }

    @Test("With `readonly`, the user can read a date, but not change it")
    func readOnlyDate() async throws {
        let page = try await ControlPage("<DatePicker readonly='true' value='2026-12-24T18:30' />")
        let picker = try #require(page.view(NSDatePicker.self))
        let date = picker.dateValue
        try page.use(NSDatePicker.self) { $0.dateValue = date + 86_400 }
        #expect(await waitUntil { page.view(NSDatePicker.self)?.dateValue == date })
        #expect(page.node.outboundEditRevision == 0)
        // It opens nothing either.
        let middle = picker.convert(CGPoint(x: picker.bounds.midX, y: picker.bounds.midY), to: page.window.hosting.superview)
        #expect(page.window.hosting.hitTest(middle)?.isDescendant(of: picker) != true)
        await page.close()
    }

    @Test("The engine reads the value of an element that only this app has")
    func controlOfApp() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerFormControl("StarRating", .numeric, valueAlias: "stars") { _ in SwiftUI.Text("Stars") }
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
        ("<Slider max='NaN' />", "max"),
        ("<Stepper step='0x1p2' />", "step"),
        ("<Toggle isOn='yes' />", "isOn"),
        ("<Toggle value='yes' />", "value"),
        ("<Toggle checked='yes' />", nil),
        ("<DisclosureGroup isExpanded='open' />", "isExpanded"),
        ("<List><Section isExpanded='no'><Text>A</Text></Section></List>", "isExpanded"),
        ("<DatePicker selection='tomorrow' />", "selection"),
        ("<ColorPicker selection='ff5500' />", "selection"),
        ("<ColorPicker selection='system-red' />", "selection"),
        ("<Slider value='1' min='0' max='2' step='0.5' />", nil),
        ("<Toggle checked='' />", nil),
        ("<DisclosureGroup isExpanded='' />", nil),
        ("<Toggle isOn>News</Toggle>", nil),
        ("<Toggle isOn='true' value='yes' />", nil),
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
