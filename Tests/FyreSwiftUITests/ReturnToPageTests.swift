#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine keeps the last pages and remembers where each scroll view was. The client has to keep up with it.
@MainActor
@Suite("Coming back to a page", .oneAtATime)
struct ReturnToPageTests {
    typealias Container = KeptPageTests.Container

    /// What is gone when the user comes back.
    enum Loss: CaseIterable {
        case nothing, views, viewsAndPageOfEngine
    }

    enum Way: CaseIterable {
        case byScript, byHand, twoSteps
    }

    @Test("The text in a field is still there, with the cursor where it was", arguments: Way.allCases, [false, true])
    func text(way: Way, isOffline: Bool) async throws {
        let tab = try await EngineTab("<VStack><TextField id=\"field\" /><Text>Form</Text></VStack>")
        try await tab.type("tea")
        let field = try #require(tab.field)
        field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
        let node = try #require(tab.node("field"))

        await tab.openHelp()
        if way == .twoSteps { await tab.openHelp() }
        if isOffline { tab.host.setSimulatedOffline(true) }
        switch way {
        case .byScript: tab.session.goBack()
        case .byHand: tab.session.navigation.path = []
        case .twoSteps: await tab.host.goHistory(tabID: tab.session.id, delta: -2)
        }
        #expect(await tab.isBack())
        #expect(tab.field === field)
        #expect(tab.node("field") === node)
        #expect(field.stringValue == "tea")
        if way == .twoSteps {
            // On a Mac, SwiftUI gives no field the focus after two pages have gone at once.
            try await tab.type("x")
        } else {
            #expect(await waitUntil { field.currentEditor()?.selectedRange == NSRange(location: 1, length: 0) })
            tab.window.press("x")
            #expect(await waitUntil { tab.textOfEngine == "txea" })
        }
        #expect(tab.session.debugDiagnostics.isEmpty)
        await tab.close()
    }

    @Test("A field that the client has built anew has the text of the engine, which hears what the user types next")
    func textOfNewView() async throws {
        let tab = try await EngineTab("<VStack><TextField id=\"field\" /><Text>Form</Text></VStack>")
        try await tab.type("tea")
        await tab.openHelp()
        try await tab.lose(.views)
        #expect(tab.field == nil)
        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { tab.field?.stringValue == "tea" })
        // The cursor is where the engine knows it, behind the last letter.
        #expect(await waitUntil { tab.field?.currentEditor()?.selectedRange == NSRange(location: 3, length: 0) })

        tab.window.press("s")
        #expect(await waitUntil { tab.textOfEngine == "teas" })
        await tab.close()
    }

    @Test("What the engine has not heard does not stay in the field")
    func lostEdit() async throws {
        let tab = try await EngineTab("<VStack><TextField id=\"field\" /><Text>Form</Text></VStack>")
        try await tab.type("tea")
        let node = try #require(tab.node("field"))
        // The engine opens the next page before it hears of the last letter.
        tab.session.navigate(to: EngineTab.help)
        tab.window.press("s")
        #expect(node.typedText == "teas")
        #expect(await waitUntil { tab.session.navigation.path.count == 1 })

        tab.session.goBack()
        #expect(await tab.isBack())
        #expect(await waitUntil { tab.field?.stringValue == "tea" })
        try await tab.type("pot")
        #expect(await waitUntil { tab.textOfEngine == "teapot" })
        await tab.close()
    }

    @Test("Closed tabs and the pages that they have covered are gone")
    func closedTabs() async throws {
        weak var geometry: GeometrySnapshot?
        weak var root: FyreNode?
        weak var covered: FyreNode?
        for _ in 0..<3 {
            let tab = try await EngineTab(Container.list.page(rows: (0..<50).map { "Row \($0)" }))
            await tab.session.measure()
            let elements = tab.session.geometry.trackedNodeCount
            #expect(elements > 10)
            covered = tab.session.store.root
            await tab.openHelp()
            await tab.session.measure()
            // Nothing of the covered page is left here.
            #expect(tab.session.geometry.trackedNodeCount < 10)
            tab.session.goBack()
            #expect(await tab.isBack())
            await tab.session.measure()
            #expect(tab.session.geometry.trackedNodeCount == elements)
            await tab.openHelp()
            geometry = tab.session.geometry
            root = tab.session.store.root
            await tab.close()
        }
        #expect(await waitUntil { geometry == nil && root == nil && covered == nil })
    }
}

/// A tab in a window, and the engine that keeps its pages. The first page is "/home".
@MainActor
private final class EngineTab {
    nonisolated static let help = URL(string: "https://app.example/help")!

    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<FyreView>

    static func stack(_ children: String) -> String { "<NavigationStack>\(children)</NavigationStack>" }

    init(_ children: String) async throws {
        host.registerRoute("/home", vml: Self.stack(children))
        host.registerRoute("/help", vml: Self.stack("<Text>Help</Text>"))
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://app.example/home"))
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 400))
        #expect(await waitUntil { self.session.hasRenderedBody && self.window.hasAppeared })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    // MARK: Pages

    var isFrozen: Bool { session.page(for: session.navigation.topEntry).isFrozen }

    func openHelp() async {
        let count = session.navigation.path.count
        session.navigate(to: Self.help)
        #expect(await waitUntil { self.session.navigation.path.count == count + 1 && !self.isFrozen })
        #expect(await waitUntil { self.scrollView == nil && self.field == nil })
        await settle()
    }

    func lose(_ loss: ReturnToPageTests.Loss) async throws {
        switch loss {
        case .nothing: return
        case .views: session.navigation.dropCoveredPages()
        case .viewsAndPageOfEngine:
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
        }
        await settle()
    }

    func isBack() async -> Bool {
        let isBack = await waitUntil {
            self.window.layout()
            return self.session.navigation.path.isEmpty && !self.isFrozen && (self.scrollView != nil || self.field != nil)
        }
        await settle()
        return isBack
    }

    // MARK: Elements

    func node(_ id: String) -> FyreNode? { session.store.root?.descendant(withID: id) }

    var textOfEngine: String? {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if case .text(let text, _, _) = node.controlState { return text }
            nodes += node.children
        }
        return nil
    }

    // MARK: Views

    var field: NSTextField? { all(NSTextField.self).first(where: \.isEditable) }
    var scrollView: NSScrollView? { all(NSScrollView.self).first }

    private func all<V: NSView>(_ type: V.Type) -> [V] {
        var found: [V] = []
        var views: [NSView] = [window.hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }

    /// Types at the end of the field, which gets the focus if it does not have it.
    func type(_ text: String) async throws {
        let field = try #require(field)
        if field.currentEditor() == nil { window.window.makeFirstResponder(field) }
        let id = node("field")?.id
        // A key that comes earlier can get lost.
        #expect(await waitUntil { self.session.pendingFocusNodeID == id })
        let end = field.stringValue.utf16.count
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        let expected = field.stringValue + text
        for letter in text { window.press(KeyEquivalent(letter)) }
        #expect(field.stringValue == expected)
        #expect(await waitUntil { self.textOfEngine == expected })
    }

    /// Waits until nothing moves any more.
    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return [all(NSScrollView.self).map(\.contentView.bounds)]
        }
    }
}
#endif
