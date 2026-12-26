#if os(macOS)
import AppKit
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport
import Synchronization
import Testing

/// Which columns a split view shows: what the page asks for, until the user hides or shows one.
@MainActor
@Suite("Columns", .oneAtATime)
struct ColumnTests {
    @Test("A column that the user hides stays hidden until the page changes its attribute")
    func hiddenByUser() async throws {
        let page = try await Page(#"columnVisibility="all""#)
        #expect(await waitUntil { page.isSidebarHidden == false })
        page.toggleSidebar()
        #expect(await waitUntil { page.isSidebarHidden == true })
        let change = #"{"attribute":"columnVisibility","value":"detailOnly"}"#
        #expect(await waitUntil { page.changes == [change] }, "\(page.changes)")

        page.set("title", to: "New")
        await page.settle()
        #expect(page.isSidebarHidden == true)
        page.set("columnVisibility", to: "detailOnly")
        await page.settle()
        #expect(page.isSidebarHidden == true)
        page.set("columnVisibility", to: "all")
        #expect(await waitUntil { page.isSidebarHidden == false })
        #expect(page.changes == [change])
        await page.close()
    }

    @Test("What the user has hidden stays hidden after a reload, unless the page now says what it wants", arguments: [nil, "all"])
    func reload(wanted: String?) async throws {
        let page = try await Page("")
        #expect(await waitUntil { page.isSidebarHidden == false })
        page.toggleSidebar()
        #expect(await waitUntil { page.isSidebarHidden == true })
        // Without the attribute, the page does not want to know.
        #expect(page.changes == [])
        await page.reload(wanted.map { "columnVisibility='\($0)'" } ?? "")
        await page.settle()
        #expect(await waitUntil { page.isSidebarHidden == (wanted == nil) })
        await page.close()
    }

    @Test("A small screen shows the column that the page prefers, and the page hears when the user goes to another one")
    func preferredCompactColumn() async throws {
        let page = try await Page(#"preferredCompactColumn="detail""#)
        let columns = try #require(page.columns)
        #expect(columns.shownColumn == .detail)
        // As the back button of an iPhone. A Mac has room for all columns.
        columns.shownColumn = .sidebar
        let change = #"{"attribute":"preferredCompactColumn","value":"sidebar"}"#
        #expect(await waitUntil { page.changes == [change] }, "\(page.changes)")

        page.set("title", to: "New")
        await page.settle()
        #expect(columns.shownColumn == .sidebar)
        page.set("preferredCompactColumn", to: "detail")
        await page.settle()
        #expect(columns.shownColumn == .sidebar)
        page.set("preferredCompactColumn", to: "content")
        #expect(await waitUntil { columns.shownColumn == .content })
        #expect(page.changes == [change])
        await page.close()
    }
}

/// A page in a window, and the engine that has sent it.
@MainActor
private final class Page {
    private static let url = URL(string: "https://fyre.local/")!

    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let heard = Mutex<[String]>([])
    private var count = 0

    init(_ attributes: String) async throws {
        host.registerRoute("/", vml: Self.vml(attributes))
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.url)
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 300))
        host.onInput { [weak self] _, _, event in
            guard case .customEvent(_, "change", let detail, _) = event else { return }
            self?.heard.withLock { $0.append(detail ?? "") }
        }
        #expect(await waitUntil { self.splitView != nil })
        await settle()
    }

    private static func vml(_ attributes: String) -> String {
        """
        <NavigationSplitView id="it" \(attributes)>
            <Text template="sidebar">Sidebar</Text><VStack template="detail"><Text id="text">0</Text></VStack>
        </NavigationSplitView>
        """
    }

    /// The user loads the page again, and the server has changed it.
    func reload(_ attributes: String) async {
        host.registerRoute("/", vml: Self.vml(attributes))
        let root = session.store.root
        session.reload()
        #expect(await waitUntil { self.session.store.root !== root })
    }

    func set(_ name: String, to value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: element("it")?.id ?? 0, name: name, value: value)])
    }

    /// The `<NavigationSplitView>` of the page.
    var columns: FyreNode? { session.store.navigationContainers.first }

    var isSidebarHidden: Bool? { splitView?.arrangedSubviews.first?.isHidden }

    /// Does what the button in the toolbar and the menu do.
    func toggleSidebar() { (splitView?.delegate as? NSSplitViewController)?.toggleSidebar(nil) }

    /// The details of the `change` events.
    var changes: [String] { heard.withLock(\.self) }

    /// Waits until everything that the engine has sent shows, and nothing moves.
    func settle() async {
        count += 1
        let text = "\(count)", marker = element("text")
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: marker?.children.first?.id ?? 0, text: text)])
        #expect(await waitUntil { self.session.geometry.renderedText(for: marker?.id ?? 0) == text })
        _ = await waitUntilStill { self.splitView?.arrangedSubviews.first?.frame }
    }

    private var splitView: NSSplitView? {
        var views = [window.window.contentView?.superview].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? NSSplitView { return view }
            views += view.subviews
        }
        return nil
    }

    /// An element of the page that the engine has now.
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
#endif
