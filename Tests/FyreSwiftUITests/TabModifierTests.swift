#if os(macOS)
import AppKit
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport
import SwiftUI
import Synchronization
import Testing

/// Compares what a page and the same tabs in SwiftUI show.
@MainActor
@Suite("Modifiers of tabs", .oneAtATime)
struct TabModifierTests {
    @Test("A tab has a help text, as in SwiftUI")
    func help() async throws {
        guard #available(macOS 27, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <TabView style="tabViewStyle(.sidebarAdaptable)">
            <Tab title="Inbox" value="inbox" style='help("Your mail")'><Text>Mail</Text></Tab>
            <TabSection header="Folders" style="defaultSectionExpansion(.automatic)">
                <Tab title="Sent" value="sent"><Text>Sent</Text></Tab>
                <Tab title="Junk" value="junk"><Text>Junk</Text></Tab>
            </TabSection>
        </TabView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let size = CGSize(width: 600, height: 400)
        let page = HostedWindow(FyreView(session: session), size: size)
        let expected = HostedWindow(SameTabs(), size: size)

        let isSame = await waitUntil {
            _ = page.draw()
            _ = expected.draw()
            let help = describe(expected)
            return !help.isEmpty && describe(page) == help
        }
        #expect(isSame, "The page has \(page.accessibilityElements)\nSwiftUI has \(expected.accessibilityElements)")

        page.close()
        expected.close()
        await engine.shutdown()
    }

    @Test("A tab and a section in a sidebar have the context menus of their styles")
    func contextMenu() async throws {
        guard #available(macOS 15.1, *) else { return }
        let stock = try await StockSidebar()
        let page = try await SidebarPage()
        let (stockList, pageList) = (try stock.list(), try page.list())
        var summer: Int?
        for row in 0..<stockList.numberOfRows {
            let stockMenu = stockList.menu(ofRow: row)
            let pageMenu = pageList.menu(ofRow: row)
            #expect(pageMenu?.items.map(\.title) == stockMenu?.items.map(\.title), "row \(row)")
            if stockMenu?.items.map(\.title) == ["Close"] { summer = row }
            for menu in [stockMenu, pageMenu].compactMap(\.self) { menu.delegate?.menuDidClose?(menu) }
        }
        let row = try #require(summer)
        let menu = try #require(pageList.menu(ofRow: row))
        menu.performActionForItem(at: 0)
        #expect(await waitUntil { page.heard == [.activate(nodeID: page.id("close"))] }, "\(page.heard)")
        menu.delegate?.menuDidClose?(menu)
        stock.close()
        await page.close()
    }

    @Test("A tab can be dragged and takes what is dropped on it, and no other row does")
    func dragAndDrop() async throws {
        guard #available(macOS 15.1, *) else { return }
        let stock = try await StockSidebar()
        let page = try await SidebarPage()
        let (stockList, pageList) = (try stock.list(), try page.list())
        var drags: [Drag] = []
        defer { for drag in drags { drag.draggingPasteboard.releaseGlobally() } }
        for row in 0..<stockList.numberOfRows {
            #expect(pageList.dragged(row: row) == stockList.dragged(row: row), "row \(row)")
            let (stockDrag, stockTakes) = stockList.drop(["a card" as NSString], onRow: row)
            let (pageDrag, pageTakes) = pageList.drop(["a card" as NSString], onRow: row)
            drags += [stockDrag, pageDrag].compactMap(\.self)
            #expect(pageTakes == stockTakes, "row \(row)")
        }
        #expect((0..<pageList.numberOfRows).contains { pageList.dragged(row: $0) == "a summer" })
        #expect(await waitUntil { stock.log.entries == [#"drop ["a card"]"#] }, "\(stock.log.entries)")
        #expect(await waitUntil { page.dropped == [["a card"]] }, "\(page.heard)")
        stock.close()
        await page.close()
    }

    @Test("A tab has the swipe actions of its style")
    func swipeActions() async throws {
        guard #available(macOS 15.1, *) else { return }
        let stock = try await StockSidebar()
        let page = try await SidebarPage()
        let expected = try #require(await waitUntilStill { stock.actions.isEmpty ? nil : stock.actions })
        #expect(await waitUntil { page.actions == expected }, "\(page.actions) != \(expected)")
        page.perform("Delete")
        #expect(await waitUntil { page.heard == [.activate(nodeID: page.id("delete"))] }, "\(page.heard)")
        stock.close()
        await page.close()
    }

    @Test("A tab has a popover, where SwiftUI has it, and the page hears when the user closes it")
    func popover() async throws {
        guard #available(macOS 15.1, *) else { return }
        let stock = try await StockSidebar()
        let page = try await SidebarPage()
        stock.model.showsHint = true
        let expected = try #require(await popoverPlace(next: stock.window.window))
        self.popover(next: stock.window.window)?.cancelOperation(nil)
        #expect(await waitUntil { !stock.model.showsHint })
        stock.close()

        page.set("hint", to: "true", on: "summer")
        #expect(await popoverPlace(next: page.window.window) == expected)
        self.popover(next: page.window.window)?.cancelOperation(nil)
        #expect(await waitUntil { page.heardDismiss(of: "summer") }, "\(page.heard)")
        #expect(await waitUntil { self.popover(next: page.window.window) == nil })
        await page.close()
    }

    @Test("A tab says what SwiftUI cannot do with a tab, and does not do it")
    func unsupported() async throws {
        guard #available(macOS 15.1, *) else { return }
        let diagnostics = try await captureDiagnostics {
            let page = try await SidebarPage(summer: """
            contextMenu(menuItems: :menu, preview: :menu); draggable('x', preview: :menu); \
            dropDestination(action: dropped, isTargeted: targeted)
            """)
            let list = try page.list()
            for row in 0..<list.numberOfRows {
                #expect(list.dragged(row: row) == nil)
                #expect(list.menu(ofRow: row)?.items.map(\.title) != ["Close"])
                let (drag, takes) = list.drop(["a card" as NSString], onRow: row)
                drag?.draggingPasteboard.releaseGlobally()
                #expect(!takes)
            }
            await page.close()
        }
        let messages = Set(diagnostics.filter { $0.code == "FYRE-MOD-002" }.map(\.message))
        #expect(messages.count == 3, "\(messages)")
    }

    /// The popover that hangs on a window.
    private func popover(next window: NSWindow) -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.parent === window && $0.className.contains("Popover") }
    }

    /// Where the popover is, seen from the window, once it has stopped moving.
    private func popoverPlace(next window: NSWindow) async -> CGRect? {
        await waitUntilStill {
            self.popover(next: window).map {
                CGRect(origin: CGPoint(x: $0.frame.minX - window.frame.minX, y: $0.frame.minY - window.frame.minY), size: $0.frame.size)
            }
        }
    }

    /// The help texts that VoiceOver finds.
    private func describe<Content: View>(_ window: HostedWindow<Content>) -> [String] {
        window.accessibilityElements.flatMap(\.all).compactMap(\.help)
    }
}

private struct SameTabs: View {
    var body: some View {
        if #available(macOS 27, *) {
            SwiftUI.TabView(selection: .constant("inbox")) {
                SwiftUI.Tab(value: "inbox") {
                    SwiftUI.Text("Mail")
                } label: {
                    SwiftUI.Text("Inbox")
                }
                    .help("Your mail")
                SwiftUI.TabSection("Folders") {
                    SwiftUI.Tab(value: "sent") {
                    SwiftUI.Text("Sent")
                } label: {
                    SwiftUI.Text("Sent")
                }
                    SwiftUI.Tab(value: "junk") {
                    SwiftUI.Text("Junk")
                } label: {
                    SwiftUI.Text("Junk")
                }
                }
                .defaultSectionExpansion(.automatic)
            }
            .tabViewStyle(.sidebarAdaptable)
        }
    }
}

/// The sidebar of `SidebarPage`, written in Swift.
@available(macOS 15.1, *)
@MainActor
private final class StockSidebar {
    final class Log { var entries: [String] = [] }
    @Observable final class Model { var showsHint = false }

    struct Content: View {
        let log: Log
        @Bindable var model: Model
        @State private var selection = "home"

        var body: some View {
            SwiftUI.TabView(selection: $selection) {
                SwiftUI.Tab(value: "home") { SwiftUI.Text("Home") } label: { SwiftUI.Text("Home") }
                SwiftUI.Tab(value: "summer") { SwiftUI.Text("Summer photos") } label: { SwiftUI.Text("Summer") }
                    .contextMenu { SwiftUI.Button("Close") {} }
                    .draggable("a summer")
                    .dropDestination(for: String.self) { log.entries.append("drop \($0)") }
                    .swipeActions { SwiftUI.Button("Delete") {} }
                    .popover(isPresented: $model.showsHint) { SwiftUI.Text("A hint").padding() }
                SwiftUI.TabSection("Playlists") {
                    SwiftUI.Tab(value: "jazz") { SwiftUI.Text("Jazz") } label: { SwiftUI.Text("Jazz") }
                }
                .contextMenu { SwiftUI.Button("Rename") {} }
            }
            .tabViewStyle(.sidebarAdaptable)
        }
    }

    let log = Log()
    let model = Model()
    let window: HostedWindow<Content>

    init() async throws {
        window = HostedWindow(Content(log: log, model: model), size: CGSize(width: 600, height: 400))
        #expect(await waitUntil { self.window.window.sidebarList?.numberOfRows == 4 })
    }

    func list() throws -> NSOutlineView { try #require(window.window.sidebarList) }

    var actions: [String] { window.accessibilityElements.flatMap(\.all).flatMap { $0.actions.map(\.name) } }

    func close() { window.close() }
}

/// A page with a sidebar in a window, and the engine that has sent it.
@MainActor
private final class SidebarPage {
    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let events = Mutex<[FyreInputEvent]>([])

    init(
        summer style: String = "contextMenu(menuItems: :menu); draggable('a summer'); dropDestination(action: dropped); "
            + "swipeActions(content: :swipe); popover(isPresented: attr(hint), content: :hint)"
    ) async throws {
        host.registerRoute("/", vml: """
        <TabView style="tabViewStyle(.sidebarAdaptable)">
            <Tab title="Home" value="home"><Text>Home</Text></Tab>
            <Tab id="summer" title="Summer" value="summer" hint="false" style="\(style)">
                <Text>Summer photos</Text>
                <Button id="close" template="menu">Close</Button>
                <Button id="delete" template="swipe">Delete</Button>
                <Text template="hint" style="padding()">A hint</Text>
            </Tab>
            <TabSection header="Playlists" style="contextMenu(menuItems: :menu)">
                <Button template="menu">Rename</Button>
                <Tab title="Jazz" value="jazz"><Text>Jazz</Text></Tab>
            </TabSection>
        </TabView>
        """)
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/")!)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 400))
        host.onInput { [weak self] _, _, event in
            switch event {
            case .activate, .customEvent: self?.events.withLock { $0.append(event) }
            default: break
            }
        }
        #expect(await waitUntil { self.window.window.sidebarList?.numberOfRows == 4 })
    }

    var heard: [FyreInputEvent] { events.withLock(\.self) }

    /// The texts of each drop.
    var dropped: [[String]] {
        struct Detail: Decodable { let text: [String] }
        return heard.compactMap { event in
            guard case .customEvent(_, "dropped", let detail, _) = event else { return nil }
            return try? JSONDecoder().decode(Detail.self, from: Data((detail ?? "").utf8)).text
        }
    }

    func heardDismiss(of id: String) -> Bool {
        heard.contains {
            guard case .customEvent(let nodeID, "dismiss", _, _) = $0 else { return false }
            return nodeID == self.id(id)
        }
    }

    var actions: [String] { window.accessibilityElements.flatMap(\.all).flatMap { $0.actions.map(\.name) } }

    func perform(_ action: String) {
        window.accessibilityElements.flatMap(\.all).first { $0.actions.contains { $0.name == action } }?
            .perform(actionNamed: action)
    }

    func id(_ element: String) -> FyreNodeID {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == element { return node.id }
            nodes += node.children
        }
        return 0
    }

    func set(_ name: String, to value: String, on element: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: id(element), name: name, value: value)])
    }

    func list() throws -> NSOutlineView { try #require(window.window.sidebarList) }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

extension NSWindow {
    /// The outline view of the sidebar, which does not have to be inside the content view.
    fileprivate var sidebarList: NSOutlineView? {
        var views = [contentView?.superview].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? NSOutlineView { return view }
            views += view.subviews
        }
        return nil
    }
}
#endif
