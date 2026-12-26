#if os(macOS)
import AppKit
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport
import SwiftUI
import Synchronization
import Testing

/// What the user of a Mac can do to the tabs of a sidebar, and what a page keeps of it.
@MainActor
@Suite("Customization of tabs", .oneAtATime)
struct TabCustomizationTests {
    @Test("A sidebar starts with its tabs where SwiftUI has them")
    func start() async throws {
        guard #available(macOS 15.4, *) else { return }
        let stock = try await StockTabs(TabViewCustomization())
        let page = try await CustomizedPage()
        let expected = try #require(await waitUntilStill { stock.rows })
        #expect(await waitUntil { page.rows == expected }, "\(page.rows) != \(expected)")
        stock.close()
        await page.close()
    }

    @Test("Two tabs or sections cannot have the same name, because UIKit would end the app")
    func doubledNames() async {
        func element(_ tag: String, _ id: FyreNodeID, _ name: String?, _ children: [FyreNode] = []) -> FyreNode {
            let attributes = name.map { ["style": "customizationID('\($0)')"] } ?? [:]
            return FyreNode(id: id, kind: .element, tagName: tag, attributes: attributes, children: children)
        }
        let entries = [
            element("Tab", 1, "a"), element("Tab", 2, nil),
            element("TabSection", 3, "c", [element("Tab", 4, "a"), element("Tab", 5, "c")]),
            element("TabSection", 6, "d", [element("Tab", 7, "e")]),
            element("TabSection", 8, "f", [element("Tab", 9, "g"), element("Tab", 10, nil)]),
        ]
        var names: [FyreNodeID: String] = [:]
        let diagnostics = await captureDiagnostics { names = TabView.customizationIDs(in: entries, session: nil) }
        var expected: [FyreNodeID: String] = [1: "a", 5: "c", 6: "d", 7: "e", 8: "f", 9: "g"]
        var problems = 2
        if #unavailable(macOS 27) { (expected[8], problems) = (nil, 3) }
        #expect(names == expected)
        #expect(diagnostics.filter { $0.code == "FYRE-MOD-002" }.count == problems)
    }

    @Test("The sidebar shows what the value of the page says, as in SwiftUI")
    func restores() async throws {
        guard #available(macOS 15.4, *) else { return }
        var saved = TabViewCustomization()
        saved[tab: "tasks"].sidebarVisibility = .hidden
        let stock = try await StockTabs(saved)
        let expected = try #require(await waitUntilStill { stock.rows })
        #expect(!expected.contains { $0.contains("Tasks") })
        stock.close()

        let page = try await CustomizedPage()
        #expect(await waitUntil { page.rows.contains { $0.contains("Tasks") } }, "\(page.rows)")
        page.set("tabs", to: String(decoding: try JSONEncoder().encode(saved), as: UTF8.self))
        #expect(await waitUntil { page.rows == expected }, "\(page.rows) != \(expected)")
        // The page has said this, so there is nothing to tell it.
        await page.settle()
        #expect(page.values.isEmpty, "\(page.values)")
        page.set("tabs", to: "")
        #expect(await waitUntil { page.rows.contains { $0.contains("Tasks") } }, "\(page.rows)")
        await page.close()
    }

    @Test("The page hears how the user has moved the tabs of a section, and can bring that back")
    func move() async throws {
        guard #available(macOS 15.4, *) else { return }
        let stock = try await StockTabs(TabViewCustomization())
        let page = try await CustomizedPage()
        let start = try #require(await waitUntilStill { stock.rows })
        #expect(await waitUntil { page.rows == start }, "\(page.rows) != \(start)")
        let row = try #require(start.firstIndex { $0.contains("Home") })
        var drags: [Drag] = []
        defer { for drag in drags { drag.draggingPasteboard.releaseGlobally() } }
        let (stockDrag, stockMoves) = try stock.list().dragUp(row: row)
        let (pageDrag, pageMoves) = try page.list().dragUp(row: row)
        drags += [stockDrag, pageDrag].compactMap(\.self)
        #expect(stockMoves && pageMoves)
        let moved = try #require(await waitUntilStill { stock.rows })
        #expect(moved != start, "\(moved)")
        #expect(await waitUntil { page.rows == moved }, "\(page.rows) != \(moved)")

        #expect(await waitUntil { !page.values.isEmpty })
        await page.settle()
        let saved = try #require(page.values.last)
        // The page keeps it, and later writes it again, as after a restart.
        page.set("tabs", to: saved)
        await page.settle()
        #expect(page.rows == moved, "\(page.rows)")
        page.set("tabs", to: "")
        #expect(await waitUntil { page.rows == start }, "\(page.rows) != \(start)")
        page.set("tabs", to: saved)
        #expect(await waitUntil { page.rows == moved }, "\(page.rows) != \(moved)")
        stock.close()
        await page.close()
    }

    @Test("A table column has no tab bar and no sidebar to be hidden in")
    func column() async throws {
        let diagnostics = try await captureDiagnostics {
            let host = LocalVMLMockHost()
            host.registerRoute("/", vml: """
            <Table>
                <TableColumn title="Name" style="defaultVisibility(.hidden, for: .tabBar)" />
                <TableRow id="apple"><Text>Apple</Text></TableRow>
            </Table>
            """)
            let engine = FyreEngine(host: host)
            let session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
            let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
            #expect(await waitUntil { window.window.outlineView?.numberOfRows == 1 })
            window.close()
            await engine.shutdown()
        }
        let messages = diagnostics.filter { $0.code == "FYRE-MOD-002" }.map(\.message)
        #expect(messages == ["A <TableColumn> is not in a tab bar or a sidebar."], "\(messages)")
    }
}

/// The sidebar of `CustomizedPage`, written in Swift.
@available(macOS 15.4, *)
@MainActor
private final class StockTabs {
    struct Content: View {
        @State var customization: TabViewCustomization
        @State private var selection = "mail"

        var body: some View {
            SwiftUI.TabView(selection: $selection) {
                SwiftUI.Tab("Mail", systemImage: "envelope", value: "mail") { SwiftUI.Text("Mail") }
                    .customizationID("mail")
                SwiftUI.Tab("Tasks", systemImage: "checklist", value: "tasks") { SwiftUI.Text("Tasks") }
                    .customizationID("tasks")
                SwiftUI.Tab("Notes", systemImage: "note", value: "notes") { SwiftUI.Text("Notes") }
                    .customizationID("notes").defaultVisibility(.hidden, for: .automatic)
                SwiftUI.Tab("Side", systemImage: "star", value: "side") { SwiftUI.Text("Side") }
                    .customizationID("side").tabPlacement(.sidebarOnly)
                SwiftUI.TabSection("Lists") {
                    SwiftUI.Tab("Work", systemImage: "folder", value: "work") { SwiftUI.Text("Work") }
                        .customizationID("work")
                    SwiftUI.Tab("Home", systemImage: "house", value: "home") { SwiftUI.Text("Home") }
                        .customizationID("home")
                }
                .customizationID("lists")
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabViewCustomization($customization)
        }
    }

    private let window: HostedWindow<Content>

    init(_ customization: TabViewCustomization) async throws {
        window = HostedWindow(Content(customization: customization), size: CGSize(width: 600, height: 400))
        #expect(await waitUntil { self.window.window.outlineView != nil })
    }

    var rows: [String] { window.sidebarRows }

    func list() throws -> NSOutlineView { try #require(window.window.outlineView) }

    func close() { window.close() }
}

/// A page with a sidebar in a window, and the engine that has sent it.
@MainActor
private final class CustomizedPage {
    private let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let heard = Mutex<[String]>([])
    private var count = 0

    init() async throws {
        host.registerRoute("/", vml: """
        <VStack>
            <TabView id="tabs" tabs="" style="tabViewStyle(.sidebarAdaptable).tabViewCustomization(attr(tabs))">
                <Tab title="Mail" value="mail" systemImage="envelope" style="customizationID('mail')"><Text>Mail</Text></Tab>
                <Tab title="Tasks" value="tasks" systemImage="checklist" style="customizationID('tasks')"><Text>Tasks</Text></Tab>
                <Tab title="Notes" value="notes" systemImage="note" style="customizationID('notes'); defaultVisibility(.hidden, for: .automatic)"><Text>Notes</Text></Tab>
                <Tab title="Side" value="side" systemImage="star" style="customizationID('side'); tabPlacement(.sidebarOnly)"><Text>Side</Text></Tab>
                <TabSection header="Lists" style="customizationID('lists')">
                    <Tab title="Work" value="work" systemImage="folder" style="customizationID('work')"><Text>Work</Text></Tab>
                    <Tab title="Home" value="home" systemImage="house" style="customizationID('home')"><Text>Home</Text></Tab>
                </TabSection>
            </TabView>
            <Text id="text">0</Text>
        </VStack>
        """)
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 400))
        host.onInput { [weak self] _, _, event in
            guard case .customEvent(_, "change", let detail, _) = event else { return }
            self?.heard.withLock { $0.append(detail ?? "") }
        }
        #expect(await waitUntil { self.window.window.outlineView != nil })
    }

    var rows: [String] { window.sidebarRows }

    func list() throws -> NSOutlineView { try #require(window.window.outlineView) }

    /// The values of the `change` events of `tabs`.
    var values: [String] {
        struct Detail: Decodable { let attribute, value: String }
        return heard.withLock(\.self).compactMap { try? JSONDecoder().decode(Detail.self, from: Data($0.utf8)) }
            .filter { $0.attribute == "tabs" }.map(\.value)
    }

    func set(_ name: String, to value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: element("tabs")?.id ?? 0, name: name, value: value)])
    }

    /// Waits until everything that the engine has sent shows.
    func settle() async {
        count += 1
        let text = "\(count)", marker = element("text")
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: marker?.children.first?.id ?? 0, text: text)])
        #expect(await waitUntil { self.session.geometry.renderedText(for: marker?.id ?? 0) == text })
    }

    private func element(_ id: String) -> FyreSubtreeNode? {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == id { return node }
            nodes += node.children
        }
        return nil
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

extension HostedWindow {
    /// What VoiceOver reads in each row of a sidebar.
    fileprivate var sidebarRows: [String] {
        accessibilityElements.flatMap(\.all).filter { $0.role.hasPrefix("AXRow") }
            .map { row in row.all.compactMap { $0.value ?? $0.label }.joined(separator: " ") }
    }
}
#endif
