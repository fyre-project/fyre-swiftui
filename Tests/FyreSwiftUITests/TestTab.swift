#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A tab in a window, and an engine that sends it whatever a test wants.
@MainActor
final class TestTab {
    struct Markup {
        let text: String

        static func stack(_ children: String, body attributes: String = "") -> Markup {
            Markup(text: "<body \(attributes)><NavigationStack>\(children)</NavigationStack></body>")
        }

        static func plain(_ children: String) -> Markup {
            Markup(text: "<body>\(children)</body>")
        }
    }

    let host = ProgrammaticMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<AnyView>
    /// Every page has nodes with other numbers.
    private var nextID: FyreNodeID = 1

    init(
        _ markup: Markup, registry: FyreElementRegistry = .standard(), around: (FyreView) -> AnyView = { AnyView($0) }
    ) async throws {
        engine = FyreEngine(host: host, registry: registry)
        engine.additionalSites = ["https://fyre.local"]
        session = try await engine.openTab()
        window = HostedWindow(around(FyreView(session: session)), size: CGSize(width: 320, height: 400))
        try show(markup, key: "home", index: 0)
        #expect(await waitUntil { self.isTopOfStack("home") })
        await settle()
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func parse(_ vml: String) throws -> FyreSubtreeNode {
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        return root.kind == .document ? try #require(root.children.first) : root
    }

    /// Sends a page as an engine does: first its nodes, and then the event. With `nil` as the `hint`, it comes in place. `source` is the
    /// link that has led there.
    func show(
        _ markup: Markup, key: String, index: Int, hint: FyrePresentationHint? = .push, title: String? = nil, source: FyreNodeID? = nil
    ) throws {
        send([.resetDocument(root: try parse(markup.text))])
        event(.committed, key: key, index: index, hint: hint, title: title, source: source)
    }

    func send(_ ops: [RenderOp]) {
        _ = host.emitOps(tabID: session.id, ops: ops)
    }

    func event(
        _ kind: FyreNavigationKind, key: String, index: Int, hint: FyrePresentationHint? = .push, title: String? = nil,
        source: FyreNodeID? = nil
    ) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id,
            kind: kind,
            url: URL(string: "https://fyre.local/\(key)")!,
            title: title,
            entryIndex: index,
            entryKey: key,
            presentationHint: hint,
            sourceNodeID: source
        ))
    }

    /// The engine cannot go back.
    func fail() {
        host.emitNavigationFailure(tabID: session.id, url: URL(string: "https://fyre.local/home")!, errorDescription: "Offline")
    }

    /// The elements that the user has tapped.
    var taps: [FyreNodeID] {
        host.recordedInputs.compactMap { if case .activate(let nodeID) = $0.event { nodeID } else { nil } }
    }

    /// The texts that the user has typed.
    var texts: [String] {
        host.recordedInputs.compactMap { input in
            if case .editControl(_, .text(let text, _, _), _, _, _) = input.event { text } else { nil }
        }
    }

    /// What the page has heard about words that an input method composes.
    var words: [FyreInputEvent] {
        host.recordedInputs.map(\.event).filter { if case .ime = $0 { true } else { false } }
    }

    func isTopOfStack(_ key: String) -> Bool {
        (session.navigation.path.last ?? session.navigation.rootEntry)?.entryKey == key && session.navigation.activeCommittedEntryKey == key
    }

    /// Whether the user can use this entry, also if its page has come in place of another one.
    func shows(_ key: String) -> Bool {
        let navigation = session.navigation
        return navigation.activeEntryKey == key && navigation.activeCommittedEntryKey == key && !session.page(for: navigation.topEntry).isFrozen
    }

    func node(where matches: (FyreNode) -> Bool) -> FyreNode? {
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            if matches(node) { return node }
            stack += node.children.reversed()
        }
        return nil
    }

    var scrollViews: [NSScrollView] { window.all(NSScrollView.self) }

    let stackID = FyreStackID.client(from: 0)

    /// What the native stack shows in front of its first page.
    var stackItems: [FyreStackItem] { session.stackItems(in: stackID) }

    /// Returns every other place at which the user sees the scroll view from now on.
    func scroll(_ scrollView: NSScrollView, to y: CGFloat) -> Jumps {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window.layout()
        return Jumps(of: scrollView, from: y)
    }

    /// Waits until nothing moves any more.
    func settle() async {
        _ = await waitUntilStill {
            window.layout()
            return scrollViews.map(\.contentView.bounds)
        }
    }
}

extension HostedWindow {
    /// The back button of a native stack.
    var backItem: NSToolbarItem? { window.toolbar?.items.first(where: isBackItem) }

    private func isBackItem(_ item: NSToolbarItem) -> Bool { item.itemIdentifier.rawValue.hasSuffix("navigationStack.back") }

    /// Presses the back button. The item is there before its button is.
    func pressBack() async throws {
        var button: AccessibilityElement?
        _ = await waitUntil {
            button = accessibilityElements(inToolbarItems: isBackItem).flatMap(\.all).first { $0.role.hasPrefix("AXButton") }
            return button != nil
        }
        _ = try #require(button).press()
    }

    func all<V: NSView>(_ type: V.Type, in view: NSView? = nil) -> [V] {
        var found: [V] = []
        var views = [view ?? hosting]
        while let view = views.popLast() {
            if let match = view as? V { found.append(match) }
            views += view.subviews.reversed()
        }
        return found
    }
}

/// Every place away from the right one at which the user has seen a scroll view.
@MainActor
final class Jumps {
    private(set) var positions: [CGFloat] = []
    private var observer: CFRunLoopObserver?

    init(of scrollView: NSScrollView, from y: CGFloat) {
        let clip = scrollView.contentView
        // Core Animation shows a frame when the run loop has nothing left to do, with the order 2,000,000. This comes right after it.
        let activity = CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activity, true, 2_000_001) { [weak self, weak clip] _, _ in
            MainActor.assumeIsolated {
                guard let self, let clip, clip.window != nil else { return }
                let position = clip.bounds.minY
                if abs(position - y) > 1, position != self.positions.last { self.positions.append(position) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    isolated deinit { observer.map(CFRunLoopObserverInvalidate) }
}
#endif
