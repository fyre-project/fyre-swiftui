#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Compares what VoiceOver gets to know about a page and about the same views written in SwiftUI.
@MainActor
@Suite("Accessibility elements", .oneAtATime)
struct AccessibilityElementsTests {
    // MARK: Elements that SwiftUI does not show as a view

    @Test("A toolbar item has its label and its position")
    func toolbarItem() async throws {
        let page = try await Page("""
        <Text style="toolbar(content: actions)">Body
            <ToolbarItem template="actions" id="item" aria-label="Compose" aria-description="Starts a message">
                <Button><Image systemName="star" /></Button>
            </ToolbarItem>
        </Text>
        """, in: { page in SwiftUI.NavigationStack { page } })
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
            <ToolbarItemGroup template="actions" id="item" aria-label="Format" disabled="true">
                <Button><Text>Bold</Text></Button><Button><Text>Italic</Text></Button>
            </ToolbarItemGroup>
        </Text>
        """, in: { page in SwiftUI.NavigationStack { page } })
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
        """, in: { page in SwiftUI.NavigationStack { page } })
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

    @Test("A table row has its attributes and its position, and a disabled one cannot be selected")
    func tableRow() async throws {
        let page = try await Page("""
        <Table selection="">
            <TableColumn title="Name" /><TableColumn title="City" />
            <TableRow id="row" aria-label="Ada from London" disabled="true">
                <Text>Ada</Text><Text>London</Text>
            </TableRow>
            <TableRow aria-hidden="true"><Text>Bob</Text><Text>Paris</Text></TableRow>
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
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(vml, startingNodeID: &nextID))
        ])
        window = HostedWindow(root(FyreView(session: session)), size: Self.size)
        let hasAppeared = await waitUntil { self.session.hasRenderedBody }
        #expect(hasAppeared)
    }

    /// Everything that VoiceOver finds in the window, also inside other elements.
    var elements: [AccessibilityElement] { window.accessibilityElements.flatMap(\.all) }

    /// Expects that VoiceOver finds the same in the page as in `view`.
    func expect(_ view: some View, sourceLocation: SourceLocation = #_sourceLocation) async {
        await compare(HostedWindow(view, size: Self.size), sourceLocation, \.accessibilityElements, \.accessibilityElements)
    }

    /// Expects that VoiceOver finds the same in the toolbar of the page as in that of `view`.
    func expectToolbar(_ view: some View, sourceLocation: SourceLocation = #_sourceLocation) async {
        await compare(
            HostedWindow(view, size: Self.size),
            sourceLocation,
            \.toolbarAccessibilityElements,
            \.toolbarAccessibilityElements
        )
    }

    private func compare<V: View>(
        _ other: HostedWindow<V>,
        _ sourceLocation: SourceLocation,
        _ read: (HostedWindow<Root>) -> [AccessibilityElement],
        _ readOther: (HostedWindow<V>) -> [AccessibilityElement]
    ) async {
        let isSame = await waitUntil(timeout: .seconds(5)) {
            let expected = readOther(other)
            return !expected.isEmpty && read(self.window) == expected
        }
        let actual = read(window).map(\.description).joined(separator: "\n")
        let expected = readOther(other).map(\.description).joined(separator: "\n")
        #expect(isSame, "The page has\n\(actual)\nSwiftUI has\n\(expected)", sourceLocation: sourceLocation)
        other.close()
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
