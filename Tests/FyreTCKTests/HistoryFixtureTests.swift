#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Back, Forward and Reload

    @Test("After back, forward and a reload, the page shows what the kit expects")
    @MainActor
    func backAndForward() async throws {
        try await Self.runHistory(updatesInBetween: false)
    }

    /// The commit and the navigation event come one after the other. It is a test of its own, so that the kit's runner, which waits
    /// for five minutes, can have both at the same time.
    @Test("The same if SwiftUI updates between the commit and the navigation event")
    @MainActor
    func backAndForwardWithUpdatesInBetween() async throws {
        try await Self.runHistory(updatesInBetween: true)
    }

    @MainActor
    private static func runHistory(updatesInBetween: Bool) async throws {
        let scenarios = try Fixture(contentsOf: fixtures("navigation/back_and_forward.json")).objects("scenarios")
        #expect(scenarios.count == 24)
        for scenario in scenarios {
            let tab = try await HistoryTab(
                dropsCoveredViews: scenario.bool("client_drops_covered_views"), updatesInBetween: updatesInBetween
            )
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab in a window. The test is the engine and the user.
///
/// The pages of the kit only name their elements. Here, the rows and what is in a scroll view get a height, and a
/// `<NavigationStack>` around everything keeps the views of a covered page.
@MainActor
private final class HistoryTab {
    @MainActor
    private final class Views {
        /// Which view of SwiftUI each element has, or had when it was last on the screen.
        private(set) var ofElements: [FyreNodeID: UUID] = [:]
        /// Also those of the other entries of a page. They have the same elements.
        private(set) var all: Set<UUID> = []

        func note(_ view: UUID, of node: FyreNodeID) {
            ofElements[node] = view
            all.insert(view)
        }
    }

    /// An element that says which view of SwiftUI it has.
    private struct Witness: View {
        let node: FyreNode
        let views: Views
        let content: AnyView?
        @State private var id = UUID()

        var body: some View {
            let _ = views.note(id, of: node.id)
            content
        }
    }

    private static let rowHeight = 430

    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    private let views = Views()
    private let dropsCoveredViews: Bool
    private let updatesInBetween: Bool
    /// Also those of covered pages, which are in no window.
    private var knownScrollViews: [NSScrollView] = []
    private var knownRows: Set<FyreNodeID> = []

    init(dropsCoveredViews: Bool, updatesInBetween: Bool) async throws {
        self.dropsCoveredViews = dropsCoveredViews
        self.updatesInBetween = updatesInBetween
        let standard = FyreElementRegistry.standard()
        let registry = FyreElementRegistry.standard()
        for tagName in ["VStack", "Text", "TextField", "Button", "ScrollView", "List"] {
            registry.registerView(tagName, descriptor: standard.elementDescriptor(for: tagName)) { [views] node in
                Witness(node: node, views: views, content: standard.renderView(for: node))
            }
        }
        FileServer(files: ["https://app.example/fonts/brand.ttf": BoxFont.file()]).serve(host)
        engine = FyreEngine(host: host, registry: registry)
        engine.additionalSites = ["https://app.example"]
        session = try await engine.openTab()
        // The navigation event always comes, however long SwiftUI takes for its update. Only shorter waits end.
        session.sleep = { duration in _ = await waitUntil(timeout: .seconds(3600)) { duration < .seconds(1) } }
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 600))
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        let expected = try step.object("expected")
        if step.has("receives") {
            try await receive(step.objects("receives"), expected, place: place)
        } else if step.has("user_types") {
            try await type(step.object("user_types"), expected, place: place)
        } else {
            try await scroll(step.object("user_scrolls"), expected, place: place)
        }
    }

    // MARK: What the engine sends

    private func receive(_ events: [Fixture], _ expected: Fixture, place: Comment) async throws {
        // A view that stays has to be where it is, whatever a command says. So first it goes somewhere else.
        // Nobody can do that behind another page.
        for scrollView in knownScrollViews where scrollView.window != nil { move(scrollView, to: scrollView.contentView.bounds.minY + 40) }
        await settle()
        let positions = Dictionary(uniqueKeysWithValues: knownScrollViews.map { ($0, $0.contentView.bounds.minY) })
        let viewsBefore = views.all
        let rowsBefore = knownRows
        let pagesBefore = session.navigation.path.count
        let fontEventsBefore = host.fontEvents.count

        // The page before a reload is still on the screen until the new one is there, so nothing else drops it.
        let isReload = try events.last?.optional("entry_key") == session.navigation.activeCommittedEntryKey
        session.navigation.maxCoveredPages = dropsCoveredViews && isReload ? 0 : 16
        var ops: [RenderOp] = []
        for (number, event) in events.enumerated() {
            if event.has("family") {
                session.receiveFontFace(try event.fontFace(tabID: session.id))
                continue
            }
            if updatesInBetween, number > 0 { await settle() }
            if event.has("ops") {
                ops = try event.objects("ops").map { complete(try $0.renderOp()) }
                session.receiveCommit(RenderCommit(tabID: session.id, sequence: session.store.lastSequence + 1, ops: ops))
            } else {
                session.receiveNavigation(try event.navigationEvent(tabID: session.id))
            }
        }
        await settle()
        if dropsCoveredViews {
            session.navigation.dropCoveredPages()
            await settle()
        }
        knownScrollViews += scrollViews.filter { !knownScrollViews.contains($0) }
        knownRows.formUnion(viewIDsOfRows)

        let fontEvents = expected.has("sends") ? try expected.fontEvents() : []
        #expect(await waitUntil { self.host.fontEvents.count >= fontEventsBefore + fontEvents.count }, place)
        #expect(Array(host.fontEvents.dropFirst(fontEventsBefore)) == fontEvents, place)

        for (id, text) in try expected.optional("texts", as: [String: String].self) ?? [:] {
            #expect(await waitUntil { self.field?.stringValue == text }, place)
            #expect(session.store.node(for: FyreNodeID(id) ?? 0)?.typedText == text, place)
        }

        if var kept = try expected.optional("must_keep_their_view", as: [NSNumber].self)?.map(\.uint64Value) {
            // A `NavigationStack` forgets the views of a page when the user leaves it with "back". So "forward" needs new ones.
            if session.navigation.path.count > pagesBefore { kept = [] }
            for (id, view) in views.ofElements where session.store.node(for: id) != nil {
                #expect(viewsBefore.contains(view) == kept.contains(id), "\(place): \(id)")
            }
            #expect(kept.isEmpty || viewIDsOfRows.isSubset(of: rowsBefore), place)
        }

        let carriedOut = try expected.objects("carries_out").map { try $0.renderOp() }
        for op in ops {
            let isCarriedOut = carriedOut.contains(op)
            switch op {
            case .scrollTo(_, _, let y, _):
                let scrollView = try #require(scrollView(isList: false), place)
                let position = try isCarriedOut ? y : #require(positions[scrollView], place)
                #expect(await waitUntil { scrollView.contentView.bounds.minY == position }, place)
            case .scrollIntoView(let row, _, _):
                let scrollView = try #require(scrollView(isList: true), place)
                if isCarriedOut {
                    #expect(await waitUntil { self.isAtTheTop(row, of: scrollView) }, place)
                } else {
                    #expect(scrollView.contentView.bounds.minY == positions[scrollView], place)
                }
            default:
                break
            }
        }
    }

    private func complete(_ op: RenderOp) -> RenderOp {
        switch op {
        case .resetDocument(let document):
            return .resetDocument(
                FyreDocument(url: document.url, isFromCache: document.isFromCache, root: complete(document.root))
            )
        case .insertSubtree(let parentID, let previousSiblingID, let node):
            return .insertSubtree(parentID: parentID, previousSiblingID: previousSiblingID, node: complete(node))
        default:
            return op
        }
    }

    private func complete(_ node: FyreSubtreeNode) -> FyreSubtreeNode {
        var attributes = node.attributes
        var children = node.children.map(complete)
        switch node.tagName {
        case "body":
            children = [
                FyreSubtreeNode(id: node.id + 1000, kind: .element, tagName: "NavigationStack", children: children),
            ]
        case "ScrollView":
            children = [
                FyreSubtreeNode(
                    id: node.id + 2000, kind: .element, tagName: "Rectangle", attributes: ["style": "frame(height: 2000)"]
                ),
            ]
        case "HStack":
            attributes["style"] = "frame(height: \(Self.rowHeight))"
        default:
            break
        }
        return FyreSubtreeNode(
            id: node.id, kind: node.kind, tagName: node.tagName, textValue: node.textValue, attributes: attributes,
            controlState: node.controlState, children: children
        )
    }

    // MARK: What the user does

    private func type(_ edit: Fixture, _ expected: Fixture, place: Comment) async throws {
        let id = try edit.number("node_id")
        let text = try edit.string("text")
        let field = try #require(field, place)
        if field.currentEditor() == nil { window.window.makeFirstResponder(field) }
        // A key that comes earlier can get lost.
        #expect(await waitUntil { self.session.pendingFocusNodeID == id }, place)
        let editor = try #require(field.currentEditor() as? NSTextView, place)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertText(
            String(text.dropFirst(editor.string.count)), replacementRange: NSRange(location: NSNotFound, length: 0)
        )

        func revision() -> UInt64? {
            host.recordedInputs.lazy.compactMap { input in
                if case .editControl(id, .text(text, _, _), let revision, _, _) = input.event { revision } else { nil }
            }.first
        }
        #expect(await waitUntil { revision() != nil }, place)
        #expect(try revision() == expected.number("sent_edit_revision"), place)
        await settle()
    }

    private func scroll(_ step: Fixture, _ expected: Fixture, place: Comment) async throws {
        let isList = step.has("comes_to_rest_at_row")
        let scrollView = try #require(scrollView(isList: isList), place)
        let reports = ScrollReports(to: session.geometry)
        let notifications = host.layoutUpdateCount

        let distance = try step.double("offset_y") - scrollView.contentView.bounds.minY
        await window.scroll(scrollView, by: Int32(distance))
        let expectedReports = try expected.get("reports", as: [Any].self).compactMap { $0 as? [String: Any] }.map(Fixture.init)
        let count = expectedReports.count
        #expect(await waitUntil { reports.all.count >= count }, place)
        await settle()
        #expect(try reports.all == expectedReports.map { try $0.scrollReport() }, place)
        #expect(await waitUntil { self.host.layoutUpdateCount > notifications }, place)
    }

    // MARK: What is on the screen

    private var field: NSTextField? { all(NSTextField.self).first(where: \.isEditable) }
    private var scrollViews: [NSScrollView] { all(NSScrollView.self) }

    private func scrollView(isList: Bool) -> NSScrollView? {
        scrollViews.first { ($0.documentView is NSTableView) == isList }
    }

    private func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }

    /// By which numbers SwiftUI knows the rows. Those that are not on the screen have no view.
    private var viewIDsOfRows: Set<FyreNodeID> {
        var nodes = [session.store.root].compactMap(\.self)
        var ids: Set<FyreNodeID> = []
        while let node = nodes.popLast() {
            if node.tagName == "HStack" { ids.insert(node.viewID) }
            nodes += node.children
        }
        return ids
    }

    private func isAtTheTop(_ row: FyreNodeID, of scrollView: NSScrollView) -> Bool {
        guard let table = scrollView.documentView as? NSTableView, let node = session.store.node(for: row),
              let index = node.parent?.children.firstIndex(where: { $0 === node }), index < table.numberOfRows
        else { return false }
        let top = scrollView.contentView.bounds.minY + scrollView.contentView.contentInsets.top
        return abs(table.rect(ofRow: index).minY - top) < 10
    }

    private func move(_ scrollView: NSScrollView, to y: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Waits until nothing moves any more.
    private func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return scrollViews.map(\.contentView.bounds)
        }
    }
}

private extension Fixture {
    func scrollReport() throws -> ScrollReports.Report {
        if has("update_scroll") {
            let report = try object("update_scroll")
            return .position(
                of: try report.number("node_id"),
                offsetY: try report.double("offset_y"),
                isFromUser: try report.bool("is_from_user")
            )
        }
        let report = try object("update_first_row")
        return .firstRow(of: try report.number("scroll_view"), try report.number("row"))
    }
}
#endif
