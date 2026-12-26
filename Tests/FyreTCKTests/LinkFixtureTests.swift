#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Links

    @Test("The engine hears a tap on a link, and its answer opens the next page or the browser")
    @MainActor
    func links() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("navigation/links.json"))
        let elements = try fixture.objects("elements").map { try $0.elementDefinition() }
        for element in FyreElementRegistry.standard().makeDialectManifest().elements {
            guard let expected = elements.first(where: { $0.tagName == element.tagName }) else { continue }
            #expect(element.linkAttributes == expected.linkAttributes, "\(element.tagName)")
            #expect(element.linkOpens == expected.linkOpens, "\(element.tagName)")
        }
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 24)
        for scenario in scenarios {
            let tab = try await LinkTab(scenario)
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await tab.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await tab.close()
        }
    }
}

/// A tab in a window. The test is the engine, the user, and the browser of the system.
@MainActor
private final class LinkTab {
    private static let hints: [FyrePresentationHint?] = [nil, .push, .replace, .sheet, .fullScreenCover, .popToRoot]

    @MainActor
    private final class Browser {
        var opened: [URL] = []
    }

    /// An entry of the history.
    private struct Entry {
        let key: String
        /// The page of the engine. Several entries can have the same one.
        let root: FyreSubtreeNode
        /// Whether the client has a native page for it, or shows it on the one that is there.
        let opensPage: Bool
    }

    private let vml: String
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<AnyView>
    private let browser = Browser()
    private var nextID: FyreNodeID = 1
    private var entries: [Entry] = []
    private var index = 0
    /// How many entries there have been.
    private var count = 0

    init(_ scenario: Fixture) async throws {
        vml = try scenario.string("vml")
        engine = FyreEngine(host: host, registry: .withLinkInPlace())
        let url = try scenario.url("url")
        session = try await engine.openTab(url: url)
        let open = OpenURLAction { [browser] url in
            browser.opened.append(url)
            return .handled
        }
        // A window that is not active only lets a click through to a link in a text with this.
        let view = FyreView(session: session).allowsWindowActivationEvents().environment(\.openURL, open)
        window = HostedWindow(AnyView(view), size: CGSize(width: 320, height: 300))
        try show(FyreNavigationEvent(tabID: session.id, kind: .committed, url: url))
        await settle()
        #expect(session.pageURL == url)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        let inputs = host.recordedInputs.count, navigations = host.recordedNavigations.count, opened = browser.opened.count
        var taps: [FyreInputEvent] = [], calls: [ProgrammaticMockHost.NavigationAction] = [], openedByEngine: [URL] = []
        if try step.optional("user") == "taps" {
            let node = try #require(session.store.root?.descendant(withID: try step.string("id")), place)
            // Only a disabled link does nothing at all.
            if !node.isDisabled { taps = [.activate(nodeID: node.id)] }
            try await tap(node, place: place)
        } else if step.has("app") {
            let url = try step.url("url"), hint = try step.choice("presentation_hint", of: Self.hints)
            session.navigate(to: url, presentationHint: hint)
            calls = [.navigate(url: url, presentationHint: hint)]
        }
        for event in try step.objects("expected") where event.has("client_gets") {
            let message = try event.object("client_gets")
            switch try message.int("event_kind") {
            case 2: try show(message)
            case 8:
                let request = try message.openURLRequest(tabID: session.id)
                host.emitOpenURL(request)
                if request.hasUserActivation { openedByEngine.append(request.url) }
            default: break
            }
        }
        await settle()
        let heard = host.recordedInputs.dropFirst(inputs).map(\.event).filter { if case .activate = $0 { true } else { false } }
        #expect(heard == taps, place)
        let actions = host.recordedNavigations.dropFirst(navigations).map(\.action)
        // The client also names the entries that are gone.
        #expect(actions.filter { if case .forgetEntry = $0 { false } else { true } } == calls, place)
        #expect(Array(browser.opened.dropFirst(opened)) == openedByEngine, place)
        #expect(session.navigation.currentEntryIndex == index, place)
        #expect(session.navigation.path.count == entries[1..<(index + 1)].count { $0.opensPage }, place)
    }

    /// A link inside of a text has no view of its own. There, it is about as far to the right as its letters.
    private func tap(_ node: FyreNode, place: Comment) async throws {
        let text = node.ancestors.first { $0.tagName == "Text" }
        session.receiveMeasurementRequest(.untilStopped)
        let box = try #require(await waitUntilStill { self.session.geometry.layoutBox(for: (text ?? node).id) }, place)
        var part = 0.5
        if let text {
            let before = text.rawChildren.prefix { $0 !== node }.map(\.textContent).joined()
            part = (Double(before.count) + Double(node.textContent.count) / 2) / Double(text.textContent.count)
        }
        window.click(global: CGRect(
            x: box.x + box.width * part - 1 + session.originInWindow.x, y: box.y + session.originInWindow.y, width: 2, height: box.height
        ))
    }

    private func show(_ message: Fixture) throws {
        let kinds: [FyreNavigationKind] = [.committed, .sameDocumentPush, .sameDocumentReplace, .sameDocumentTraverse]
        let source = try message.optional("source", as: String.self).map { id in
            try #require(session.store.root?.descendant(withID: id)?.id)
        }
        try show(FyreNavigationEvent(
            tabID: session.id,
            kind: message.choice("kind", of: kinds),
            url: message.url("url"),
            entryIndex: message.int("entry_index"),
            presentationHint: message.choice("presentation_hint", of: Self.hints),
            isRestored: message.bool("is_restored"),
            sourceNodeID: source
        ))
    }

    /// Does what the engine does.
    private func show(_ event: FyreNavigationEvent) throws {
        let isBack = event.isRestored || event.kind == .sameDocumentTraverse
        let isNew = !isBack && event.kind != .sameDocumentReplace
        if isNew {
            let root = event.kind == .committed ? try page() : entries[index].root
            // A page that takes the place of another one in the history does the same on the screen.
            let opensPage = event.presentationHint == .replace ? entries[event.entryIndex].opensPage : event.presentationHint == .push
            count += 1
            entries = entries.prefix(event.entryIndex) + [Entry(key: "entry \(count)", root: root, opensPage: opensPage)]
        }
        index = event.entryIndex
        if event.kind == .committed { host.emitOps(tabID: session.id, ops: [.resetDocument(root: entries[index].root)]) }
        host.emitNavigation(FyreNavigationEvent(
            tabID: event.tabID, kind: event.kind, url: event.url, entryIndex: index, entryKey: entries[index].key,
            presentationHint: event.presentationHint, isRestored: event.isRestored, sourceNodeID: event.sourceNodeID
        ))
    }

    /// The elements of a new page, with numbers that no other one has.
    private func page() throws -> FyreSubtreeNode {
        let root = try LocalVMLParser.parse(vml, manifest: engine.registry.makeDialectManifest(), startingNodeID: &nextID)
        return try #require(root.children.first)
    }

    /// Waits until the client has heard everything, the engine too, and nothing moves any more.
    private func settle() async {
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
        _ = await waitUntilStill {
            window.layout()
            return host.recordedInputs.count
        }
    }
}
#endif
