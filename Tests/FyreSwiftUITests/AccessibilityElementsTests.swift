#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Compares what VoiceOver gets to know about a page and about the same views written in SwiftUI.
@MainActor
@Suite("Accessibility elements", .oneAtATime)
struct AccessibilityElementsTests {
    // MARK: Roles and states

    @Test("aria-checked is the state of a toggle", arguments: ["checkbox", "radio", "switch"], ["true", "false", "mixed"])
    func checked(role: String, state: String) async throws {
        let page = try await Page("""
        <HStack role="\(role)" aria-checked="\(state)"><Image systemName="star" /><Text>Wifi</Text></HStack>
        """)
        let sources = Binding.constant([state != "false", state == "true"])
        let toggle = SwiftUI.Toggle("Wifi", sources: sources, isOn: \.self)
        if role == "switch" {
            // A real switch on a Mac is an AppKit view next to its label. This makes one element of both.
            await page.expect(toggle.toggleStyle(.button))
        } else {
            await page.expect(toggle.toggleStyle(.checkbox))
        }
        await page.close()
    }

    @Test("VoiceOver presses the button inside a checkbox, and clicks where the page listens for taps")
    func pressCheckbox() async throws {
        let page = try await Page("""
        <VStack>
            <HStack role="checkbox"><Button><Text>Wifi</Text></Button></HStack>
            <HStack role="checkbox" style="onTapGesture(perform: flip)"><Text>Music</Text></HStack>
        </VStack>
        """)
        #expect(await waitUntil { page.elements.count == 2 })
        // An element that says no gets a click in its middle.
        #expect(page.elements.map { $0.press() } == [true, false])
        await page.close()
    }

    @Test("An element with one of these roles is one element with the text inside as its label", arguments: [
        ("button", .isButton), ("menuitem", .isButton), ("tab", .isButton), ("link", .isLink), ("img", .isImage),
    ] as [(String, AccessibilityTraits)])
    func oneElement(role: String, trait: AccessibilityTraits) async throws {
        let page = try await Page("""
        <VStack>
            <HStack role="\(role)"><Image systemName="star" /><Text>One</Text><Text>Two</Text></HStack>
            <HStack role="\(role)" aria-label="Three" aria-disabled="true"><Text>Four</Text></HStack>
        </VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.HStack { SwiftUI.Image(systemName: "star"); SwiftUI.Text("One"); SwiftUI.Text("Two") }
                .accessibilityElement(children: .combine).accessibilityAddTraits(trait)
            SwiftUI.Text("Four")
                .accessibilityElement(children: .combine).accessibilityAddTraits(trait)
                .accessibilityLabel("Three").disabled(true)
        })
        #expect(page.elements.map(\.label) == ["One, Two", "Three"])
        await page.close()
    }

    @Test("VoiceOver finds every element where it is, also in front of a background")
    func places() async throws {
        let page = try await Page("""
        <VStack>
            <HStack>
                <Menu style="fixedSize()"><Text template="label">More</Text><Button>Share</Button></Menu>
                <Spacer />
            </HStack>
            <HStack style="background(.red)">
                <TextField value="Ada" style="frame(width: 80).padding(8).background(.blue)" /><Spacer />
            </HStack>
            <HStack style="border(.red)">
                <Picker selection="a" style="fixedSize().padding(8).background(.blue)">
                    <Text template="label">Pick</Text><Text tag="a">Apple</Text>
                </Picker>
                <Spacer />
            </HStack>
            <HStack style="overlay(.red.opacity(0.1))"><Button>Buy</Button><Spacer /></HStack>
            <HStack style="padding(8).background(.red, in: .capsule)"><Text>Price</Text><Spacer /></HStack>
            <HStack aria-label="Name"><TextField value="Bob" style="frame(width: 80)" /><Spacer /></HStack>
        </VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.HStack {
                SwiftUI.Menu("More") { SwiftUI.Button("Share") {} }.fixedSize()
                SwiftUI.Spacer()
            }
            SwiftUI.HStack {
                SwiftUI.TextField("", text: .constant("Ada")).frame(width: 80).padding(8).background(.blue)
                SwiftUI.Spacer()
            }
            .background(.red)
            SwiftUI.HStack {
                SwiftUI.Picker("Pick", selection: .constant("a")) { SwiftUI.Text("Apple").tag("a") }
                    .fixedSize().padding(8).background(.blue)
                SwiftUI.Spacer()
            }
            .border(.red)
            SwiftUI.HStack { SwiftUI.Button("Buy") {}; SwiftUI.Spacer() }.overlay(.red.opacity(0.1))
            SwiftUI.HStack { SwiftUI.Text("Price"); SwiftUI.Spacer() }.padding(8).background(.red, in: .capsule)
            SwiftUI.HStack {
                SwiftUI.TextField("", text: .constant("Bob")).frame(width: 80)
                SwiftUI.Spacer()
            }
            .accessibilityLabel("Name")
        }, atSamePlaces: true)
        await page.close()
    }

    @Test("An element that a page can move VoiceOver to is the same as in SwiftUI")
    func focused() async throws {
        guard #available(macOS 26, *) else { return }
        struct Expected: SwiftUI.View {
            @AccessibilityFocusState private var focus: String?
            @AccessibilityFocusState(for: .voiceOver) private var isFocused: Bool

            var body: some SwiftUI.View {
                SwiftUI.VStack {
                    SwiftUI.Text("Wrong password").padding(8).background(.red).accessibilityFocused($focus, equals: "error")
                    SwiftUI.Button("Retry") {}.accessibilityFocused($isFocused)
                }
                .accessibilityDefaultFocus($focus, "error")
            }
        }
        let page = try await Page("""
        <VStack style="accessibilityDefaultFocus(attr(focus), .error)">
            <Text focus="error" style="padding(8).background(.red).accessibilityFocused(attr(focus), equals: .error)">Wrong password</Text>
            <Button isFocused="true" style="accessibilityFocused(attr(isFocused), technologies: .voiceOver)">Retry</Button>
        </VStack>
        """)
        await page.expect(Expected(), atSamePlaces: true)
        // Nobody has moved VoiceOver.
        #expect(await page.sentEvents().isEmpty)
        await page.close()
    }

    @Test("A view can name a custom action, which VoiceOver offers and does")
    func actionNamedByView() async throws {
        let page = try await ControlPage("""
        <HStack style="accessibilityElement(children: .combine).accessibilityAction(action: marked, label: name)">
            <Text>Mail</Text><Text template="name">Mark as read</Text>
        </HStack>
        """, element: "HStack")
        let elements = page.window.accessibilityElements.flatMap(\.all)
        // Combined text is the value of an element on a Mac, also in SwiftUI.
        let mail = try #require(elements.first { $0.value == "Mail" })
        #expect(mail.actions.map(\.name) == ["Mark as read"])
        mail.perform(actionNamed: "Mark as read")
        #expect(await waitUntil {
            page.heard.contains { if case .customEvent(page.node.id, "marked", _, true) = $0 { true } else { false } }
        })
        await page.close()
    }

    @Test("aria-disabled disables an element and everything inside it")
    func disabled() async throws {
        let page = try await Page("""
        <VStack aria-disabled="true"><Text>Text</Text><Button><Text>Button</Text></Button><Toggle isOn="true">Toggle</Toggle></VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.Text("Text")
            SwiftUI.Button("Button") {}
            SwiftUI.Toggle("Toggle", isOn: .constant(true))
        }.disabled(true))
        await page.close()
    }

    @Test("What a <body> says to VoiceOver applies to the whole page")
    func body() async throws {
        let content = "<VStack><Text>One</Text><Button><Text>Two</Text></Button></VStack>"
        let page = try await Page("<body role='main' aria-label='Shop'>\(content)</body>")
        await page.expect(SwiftUI.VStack { SwiftUI.Text("One"); SwiftUI.Button("Two") {} }
            .accessibilityElement(children: .contain).accessibilityLabel("Shop"))
        await page.close()

        let disabled = try await Page("<body aria-disabled='true'>\(content)</body>")
        await disabled.expect(SwiftUI.VStack { SwiftUI.Text("One"); SwiftUI.Button("Two") {} }.disabled(true))
        await disabled.close()

        let hidden = try await Page("<body aria-hidden='true'>\(content)</body>")
        #expect(hidden.elements.isEmpty)
        await hidden.close()
    }

    @Test("A landmark keeps its children apart", arguments: [
        "banner", "complementary", "contentinfo", "form", "group", "list", "listitem", "main", "navigation", "region",
        "search", "tabpanel", "toolbar",
    ])
    func landmark(role: String) async throws {
        let page = try await Page("""
        <VStack role="\(role)" aria-label="Shop"><Text>One</Text><Button><Text>Two</Text></Button></VStack>
        """)
        await page.expect(SwiftUI.VStack { SwiftUI.Text("One"); SwiftUI.Button("Two") {} }
            .accessibilityElement(children: .contain).accessibilityLabel("Shop"))
        await page.close()
    }

    @Test("These roles change nothing about the element or what it holds", arguments: [
        "alert", "status", "textbox", "none", "presentation",
    ])
    func rolesWithoutTrait(role: String) async throws {
        let page = try await Page("""
        <VStack role="\(role)"><Image systemName="star" /><Button><Text>Undo</Text></Button><TextField value="Ada" /></VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.Image(systemName: "star")
            SwiftUI.Button("Undo") {}
            SwiftUI.TextField("", text: .constant("Ada"))
        })
        await page.close()
    }

    @Test("An image without a role is hidden", arguments: ["none", "presentation"])
    func decorativeImage(role: String) async throws {
        let page = try await Page("""
        <HStack><Image systemName="star" role="\(role)" /><Text>Wifi</Text></HStack>
        """)
        await page.expect(SwiftUI.Text("Wifi"))
        await page.close()
    }

    @Test("The role of a button is that of SwiftUI", arguments: ["destructive", "cancel", "link", "none"])
    func buttonRole(role: String) async throws {
        let page = try await Page("<Button role='\(role)'><Text>Delete</Text></Button>")
        await page.expect(SwiftUI.Button("Delete") {})
        await page.close()
    }

    @Test("A control keeps its own state when its role is written out")
    func controlWithRole() async throws {
        let page = try await Page("""
        <VStack><Toggle role="checkbox" isOn="true">Wifi</Toggle><Slider role="slider" value="0.5" /></VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.Toggle("Wifi", isOn: .constant(true))
            SwiftUI.Slider(value: .constant(0.5))
        })
        await page.close()
    }

    @Test("A range is a percentage in the format of the user", arguments: [
        ("en", "3", "1", "5", "50%"), ("fr", "3", "1", "5", "50\u{A0}%"), ("tr", "45", "0", "100", "%45"),
        ("en", "150", "0", "100", "100%"), ("en", "-1e300", "0", "100", "0%"), ("en", "nan", "0", "100", "nan"),
        ("en", "7", "", "", "7"),
    ])
    func percentage(locale: String, now: String, min: String, max: String, expected: String) async throws {
        let page = try await Page("""
        <Text aria-valuenow="\(now)" aria-valuemin="\(min)" aria-valuemax="\(max)">Volume</Text>
        """, in: { $0.environment(\.locale, Locale(identifier: locale)) })
        #expect(await waitUntil { page.elements.first?.value != nil })
        #expect(page.elements.map(\.value) == [expected])
        await page.close()
    }

    @Test("A slider and a progress bar are one element with their value", arguments: ["slider", "progressbar"])
    func range(role: String) async throws {
        let page = try await Page("""
        <HStack role="\(role)" aria-valuenow="3" aria-valuemin="1" aria-valuemax="5"><Text>Sent</Text><Text>files</Text></HStack>
        """)
        let row = SwiftUI.HStack { SwiftUI.Text("Sent"); SwiftUI.Text("files") }
        if role == "progressbar" {
            await page.expect(SwiftUI.ProgressView(value: 0.5) { row }.accessibilityElement(children: .combine)
                .accessibilityLabel("Sent, files").accessibilityValue("50%"))
        } else {
            await page.expect(row.accessibilityElement(children: .combine).accessibilityValue("50%"))
        }
        await page.close()
    }

    @Test("A stepper has its value, and says which of its buttons work")
    func stepper() async throws {
        let page = try await Page("""
        <VStack>
            <Stepper value="3" in="0...20"><Text>Size</Text></Stepper>
            <Stepper value="20" lowerBound="0" upperBound="20"><Text>Most</Text></Stepper>
            <Stepper value="-1"><Text>Free</Text></Stepper>
            <Stepper value="0.5" step="0.25"><Text>Ratio</Text></Stepper>
        </VStack>
        """)
        await page.expect(SwiftUI.VStack {
            SwiftUI.Stepper("Size", value: .constant(3), in: 0...20)
            SwiftUI.Stepper("Most", value: .constant(20), in: 0...20)
            SwiftUI.Stepper("Free", value: .constant(-1))
            SwiftUI.Stepper("Ratio", value: .constant(0.5), step: 0.25)
        })
        await page.close()
    }

    @Test("aria-expanded is said in the language of the user", arguments: [
        ("en", "true", "Expanded"), ("fr", "false", "Réduit"), ("pt-BR", "false", "Recolhido"), ("de", "true", "Ausgeklappt"),
    ])
    func expanded(locale: String, state: String, expected: String) async throws {
        let page = try await Page("""
        <HStack role="button" aria-expanded="\(state)"><Text>More</Text></HStack>
        """, in: { $0.environment(\.locale, Locale(identifier: locale)) })
        #expect(await waitUntil { page.elements.first?.value != nil })
        #expect(page.elements.map(\.value) == [expected])
        await page.close()
    }

    @Test("aria-expanded leaves the text in a field alone")
    func expandedField() async throws {
        let page = try await Page("""
        <VStack aria-expanded="true"><TextField value="Ada" aria-expanded="true" /></VStack>
        """)
        await page.expect(SwiftUI.TextField("", text: .constant("Ada")))
        await page.close()
    }

    // MARK: Elements that SwiftUI does not show as a view

    @Test("A toolbar item has its label and its position")
    func toolbarItem() async throws {
        let page = try await Page("""
        <Text style="toolbar(content: actions)">Body
            <ToolbarItem template="actions" id="item" aria-label="Compose" aria-description="Starts a message">
                <Button><Image systemName="star" /></Button>
            </ToolbarItem>
        </Text>
        """)
        await page.expectToolbar(SwiftUI.NavigationStack {
            SwiftUI.Text("Body").toolbar {
                SwiftUI.ToolbarItem {
                    SwiftUI.Button {} label: { SwiftUI.Image(systemName: "star") }
                        .accessibilityLabel("Compose").accessibilityHint("Starts a message")
                }
            }
        })
        #expect(await page.hasBox("item", around: ["Button"]))
        await page.close()
    }

    @Test("The buttons of a labeled toolbar group keep their own labels")
    func toolbarItemGroup() async throws {
        let page = try await Page("""
        <Text style="toolbar(content: actions)">Body
            <ToolbarItemGroup template="actions" id="item" aria-label="Format" aria-disabled="true">
                <Button><Text>Bold</Text></Button><Button><Text>Italic</Text></Button>
            </ToolbarItemGroup>
        </Text>
        """)
        await page.expectToolbar(SwiftUI.NavigationStack {
            SwiftUI.Text("Body").toolbar {
                SwiftUI.ToolbarItemGroup {
                    ForEach(["Bold", "Italic"], id: \.self) {
                        SwiftUI.Button($0) {}
                            .accessibilityElement(children: .contain).accessibilityLabel("Format").disabled(true)
                    }
                }
            }
        })
        #expect(await page.hasBox("item", around: ["Button", "Button"]))
        await page.close()
    }

    @Test("A toolbar item without its last button is no longer on the screen")
    func emptyToolbarItem() async throws {
        let page = try await Page("""
        <Text style="toolbar(content: actions)">Body
            <ToolbarItem template="actions" id="item"><Button><Text>Go</Text></Button></ToolbarItem>
        </Text>
        """)
        #expect(await page.hasBox("item", around: ["Button"]))
        page.remove("Button")
        #expect(await waitUntil { !page.session.geometry.isRendered(page.node(id: "item").id) })
        await page.close()
    }

    @available(macOS 15.4, *)
    @Test("A tab has its label, and disabled turns off the tab and not what it shows")
    func tab() async throws {
        let page = try await Page("""
        <TabView style="tabViewStyle(.grouped)">
            <Tab id="tab" title="A" value="a" aria-label="First" aria-description="Hint" aria-valuetext="New" disabled="true">
                <Button><Text>In A</Text></Button>
            </Tab>
            <Tab title="B" value="b"><Text>In B</Text></Tab>
        </TabView>
        """)
        await page.expect(SwiftUI.TabView(selection: .constant("a")) {
            SwiftUI.Tab(value: "a") { SwiftUI.Button("In A") {} } label: { SwiftUI.Text("A") }
                .accessibilityLabel("First").accessibilityHint("Hint").accessibilityValue("New").disabled(true)
            SwiftUI.Tab(value: "b") { SwiftUI.Text("In B") } label: { SwiftUI.Text("B") }
        }.tabViewStyle(.grouped))
        #expect(page.elements.contains { $0.label == "First" })
        #expect(page.elements.contains { $0.role == "AXButton" && $0.isEnabled })
        #expect(await page.hasBox("tab", around: ["Button"]))
        await page.close()
    }

    @Test("A table row has its attributes and its position, and a disabled one cannot be selected", arguments: [
        ("", "", ""),
        (#"<TableColumn title="ID" hidden="true" />"#, "<Text>1</Text>", "<Text>2</Text>"),
    ])
    func tableRow(firstColumn: String, firstCell: String, firstCellBelow: String) async throws {
        let page = try await Page("""
        <Table selection="">
            \(firstColumn)<TableColumn title="Name" /><TableColumn title="City" />
            <TableRow id="row" aria-label="Ada from London" aria-disabled="true">
                \(firstCell)<Text>Ada</Text><Text>London</Text>
            </TableRow>
            <TableRow id="below" aria-hidden="true">\(firstCellBelow)<Text>Bob</Text><Text>Paris</Text></TableRow>
        </Table>
        """)
        struct Row: Identifiable { let id: Int; let name: String; let city: String }
        await page.expect(SwiftUI.Table(of: Row.self, selection: .constant(nil as Int?)) {
            SwiftUI.TableColumn("Name") { row in
                SwiftUI.Text(row.name).disabled(row.id == 1).accessibilityHidden(row.id == 2)
                    .accessibilityLabel("Ada from London", isEnabled: row.id == 1)
            }
            SwiftUI.TableColumn("City") { row in
                SwiftUI.Text(row.city).disabled(row.id == 1).accessibilityHidden(row.id == 2)
            }
        } rows: {
            SwiftUI.TableRow(Row(id: 1, name: "Ada", city: "London")).selectionDisabled()
            SwiftUI.TableRow(Row(id: 2, name: "Bob", city: "Paris"))
        })
        #expect(page.elements.contains { $0.value == "London" && !$0.isEnabled })
        #expect(await page.hasBox("row", around: ["Text", "Text"]))

        let table = try #require(page.find(NSOutlineView.self))
        let canSelect = try (0..<2).map { row in
            table.delegate?.outlineView?(table, shouldSelectItem: try #require(table.item(atRow: row)))
        }
        #expect(canSelect == [false, true])
        await page.close()
    }

    @Test("The label of a table row is on its first cell that is not hidden")
    func labelOfARowWithAHiddenCell() async throws {
        let page = try await Page("""
        <Table>
            <TableColumn title="ID" /><TableColumn title="Name" />
            <TableRow aria-label="Ada from London"><Text hidden="true">1</Text><Text>Ada</Text></TableRow>
        </Table>
        """)
        #expect(await waitUntil { page.elements.contains { $0.value == "Ada from London" } }, "\(page.elements)")
        await page.close()
    }

    @Test("The header and the footer of a picker section are not options")
    func pickerSectionHeader() async throws {
        let page = try await Page("""
        <Picker selection="a" style="pickerStyle(.inline)">
            <Text template="label">Pick</Text>
            <Section>
                <Text template="header">Fruits</Text><Text tag="a">Apple</Text>
                <Text template="footer">Fresh</Text>
            </Section>
            <Text tag="c">Carrot</Text>
        </Picker>
        """)
        await page.expect(SwiftUI.Picker("Pick", selection: .constant("a")) {
            SwiftUI.Section {
                SwiftUI.Text("Apple").tag("a")
            } header: {
                SwiftUI.Text("Fruits")
            } footer: {
                SwiftUI.Text("Fresh")
            }
            SwiftUI.Text("Carrot").tag("c")
        }.pickerStyle(.inline))
        await page.close()
    }

    @Test("The header of a picker section has the attributes of the section")
    func pickerSection() async throws {
        let page = try await Page("""
        <Picker selection="a" style="pickerStyle(.inline)">
            <Text template="label">Pick</Text>
            <Section id="section" aria-label="Fruits">
                <Text template="header">F</Text><Text tag="a">Apple</Text><Text tag="b">Banana</Text>
            </Section>
            <Text tag="c">Carrot</Text>
        </Picker>
        """)
        let labels = ["Fruits", "Apple", "Banana", "Carrot"]
        #expect(await waitUntil { page.elements.compactMap(\.label) == labels })
        #expect(await page.hasBox("section", around: ["Text", "Text", "Text"]))
        await page.close()
    }
}

/// A page in a window that nobody sees.
@MainActor
private final class Page<Root: View> {
    private static var size: CGSize { CGSize(width: 400, height: 300) }

    let session: FyreTabSession
    private let engine: FyreEngine
    private let host = ProgrammaticMockHost()
    private let window: HostedWindow<Root>

    init(_ vml: String, in root: (FyreView) -> Root) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID))
        ])
        window = HostedWindow(root(FyreView(session: session)), size: Self.size)
        let hasAppeared = await waitUntil { self.session.hasRenderedBody }
        #expect(hasAppeared)
    }

    /// Everything that VoiceOver finds in the window, also inside other elements.
    var elements: [AccessibilityElement] { window.accessibilityElements.flatMap(\.all) }

    /// Expects that VoiceOver finds the same in the page as in `view`.
    func expect(
        _ view: some View,
        atSamePlaces: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        // A page fills its window.
        let other = HostedWindow(view.frame(maxWidth: .infinity, maxHeight: .infinity), size: Self.size)
        await expect(
            { window.accessibilityElements },
            toBe: { other.accessibilityElements },
            atSamePlaces: atSamePlaces,
            sourceLocation: sourceLocation
        )
        other.close()
    }

    /// Expects that VoiceOver finds the same in the toolbar of the page as in that of `view`.
    func expectToolbar(_ view: some View, sourceLocation: SourceLocation = #_sourceLocation) async {
        let other = HostedWindow(view, size: Self.size)
        await expect(
            { window.toolbarAccessibilityElements },
            toBe: { other.toolbarAccessibilityElements },
            atSamePlaces: false,
            sourceLocation: sourceLocation
        )
        other.close()
    }

    private func expect(
        _ read: () -> [AccessibilityElement],
        toBe readExpected: () -> [AccessibilityElement],
        atSamePlaces: Bool,
        sourceLocation: SourceLocation
    ) async {
        let isSame = await waitUntil(timeout: .seconds(5)) {
            let (page, expected) = (read(), readExpected())
            guard !expected.isEmpty, page == expected else { return false }
            return !atSamePlaces
                || zip(page.flatMap(\.all), expected.flatMap(\.all)).allSatisfy { $0.isAtPlace(of: $1) }
        }
        let page = read().map(\.description).joined(separator: "\n")
        let expected = readExpected().map(\.description).joined(separator: "\n")
        #expect(isSame, "The page has\n\(page)\nSwiftUI has\n\(expected)", sourceLocation: sourceLocation)
    }

    /// The events that the client has sent.
    func sentEvents() async -> [FyreInputEvent] {
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.map(\.event).filter { $0 != last }
    }

    func node(id: String) -> FyreNode { nodes.first { $0.explicitID == id }! }

    private var nodes: [FyreNode] {
        var found: [FyreNode] = []
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            found.append(node)
            stack += node.children.reversed()
        }
        return found
    }

    /// Whether the box of the element goes around those of its children with these tags.
    func hasBox(_ id: String, around tags: [String]) async -> Bool {
        await waitUntil(timeout: .seconds(5)) {
            let node = self.node(id: id)
            let children = node.children.filter { $0.kind == .element && tags.contains($0.tagName) }
            let boxes = children.compactMap { self.session.geometry.layoutBox(for: $0.id) }.map(CGRect.init)
            guard boxes.count == tags.count, let box = self.session.geometry.layoutBox(for: node.id) else { return false }
            return !CGRect(box).isEmpty && CGRect(box) == boxes.reduce(CGRect.null) { $0.union($1) }
        }
    }

    func remove(_ tagName: String) {
        host.emitOps(tabID: session.id, ops: nodes.filter { $0.tagName == tagName }.map { .removeNode(nodeID: $0.id) })
    }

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

extension Page where Root == FyreView {
    convenience init(_ vml: String) async throws {
        try await self.init(vml, in: { $0 })
    }
}

extension CGRect {
    fileprivate init(_ rect: FyreRect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}
#endif
