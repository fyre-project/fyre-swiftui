#if os(macOS)
import AppKit
import FyreBridge
import FyreSwiftUI
import FyreTestSupport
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

    @Test("What the user has hidden stays hidden on the next page, unless that one says what it wants", arguments: [nil, "all"])
    func nextPage(wanted: String?) async throws {
        let page = try await Page("")
        #expect(await waitUntil { page.isSidebarHidden == false })
        page.toggleSidebar()
        #expect(await waitUntil { page.isSidebarHidden == true })
        // Without the attribute, the page does not want to know.
        #expect(page.changes == [])
        try page.show(wanted.map { "columnVisibility='\($0)'" } ?? "")
        await page.settle()
        #expect(await waitUntil { page.isSidebarHidden == (wanted == nil) })
        await page.close()
    }
}

@MainActor
private final class Page {
    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private var nextID: FyreNodeID = 1
    private var count = 0

    init(_ attributes: String) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 300))
        try show(attributes)
        #expect(await waitUntil { self.splitView != nil })
        await settle()
    }

    /// Each page has the same elements with other numbers.
    func show(_ attributes: String) throws {
        let root = try LocalVMLParser.parse("""
        <NavigationSplitView id="it" \(attributes)>
            <Text template="sidebar">Sidebar</Text><VStack template="detail"><Text id="text">0</Text></VStack>
        </NavigationSplitView>
        """, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
    }

    func set(_ name: String, to value: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node("it"), name: name, value: value)])
    }

    /// The view with the columns, once it does not move any more.
    var isSidebarHidden: Bool? { splitView?.arrangedSubviews.first?.isHidden }

    /// Does what the button in the toolbar and the menu do.
    func toggleSidebar() { (splitView?.delegate as? NSSplitViewController)?.toggleSidebar(nil) }

    /// The details of the `change` events.
    var changes: [String] {
        host.recordedInputs.compactMap { input in
            guard case .customEvent(_, "change", let detail, _) = input.event else { return nil }
            return detail
        }
    }

    /// Waits until everything that the engine has sent shows, and nothing moves.
    func settle() async {
        count += 1
        let text = "\(count)"
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: node("text") + 1, text: text)])
        #expect(await waitUntil { self.session.geometry.renderedText(for: self.node("text")) == text })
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

    private func node(_ id: String) -> FyreNodeID {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.explicitID == id { return node.id }
            nodes += node.children
        }
        return 0
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
