#if !os(watchOS)
import Observation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// SwiftUI can keep the session of a closed tab, and with a rich text editor it does so for good (#268). These tests keep it on
/// purpose. What it has held must be gone.
@MainActor
@Suite("Closed tabs", .oneAtATime)
struct ClosedTabTests {
    /// Where the user types before the tab closes.
    enum Input: CaseIterable {
        case nothing, textField, secureField
        #if !os(tvOS)
        case textEditor, richTextEditor, untouchedRichTextEditor, search
        #endif

        var page: String {
            let picture = "<Text>Page</Text><Picture />"
            return switch self {
            case .nothing: "<VStack>\(picture)</VStack>"
            case .textField: "<VStack>\(picture)<TextField /></VStack>"
            case .secureField: "<VStack>\(picture)<SecureField /></VStack>"
            #if !os(tvOS)
            case .textEditor: "<VStack>\(picture)<TextEditor /></VStack>"
            case .richTextEditor, .untouchedRichTextEditor: "<VStack>\(picture)<TextEditor rich='true' /></VStack>"
            case .search:
                "<NavigationStack><VStack query='' style='searchable(text: attr(query))'>\(picture)</VStack></NavigationStack>"
            #endif
            }
        }

        @MainActor
        func type(_ text: String, in window: HostedWindow<FyreView>) {
            switch self {
            case .nothing: break
            case .textField, .secureField: window.write(text, in: 0)
            #if !os(tvOS)
            case .textEditor, .richTextEditor: window.writeInEditor(text)
            case .untouchedRichTextEditor: break
            case .search: window.writeInSearch(text)
            #endif
            }
        }
    }

    @Test("A view that has opened its tab itself closes it, and the page is gone with everything in it", arguments: Input.allCases)
    func tabOfView(input: Input) async throws {
        let app = SmallApp(page: input.page)
        await app.show(FyreView(url: app.address, engine: app.engine))
        #expect(await waitUntil { app.shown.pixels != nil })
        let session = try #require(app.shown.session)
        weak let root = session.store.root
        #expect(root != nil && app.shown.element != nil)
        app.window.map { input.type("Ada", in: $0) }
        app.window?.layout()

        app.closeWindow()
        #expect(await waitUntil { session.store.root == nil && session.store.nodeCount == 0 })
        #expect(await waitUntil { app.shown.element == nil && app.shown.pixels == nil })
        // Each element is in the environment of what it contains. So with a control, SwiftUI also keeps those around it.
        #expect(root?.children.isEmpty ?? true)
        await app.engine.shutdown()
    }

    @Test("A page stays as long as somebody sees it or its tab is open, and goes with the last of them", arguments: [true, false])
    func order(closesTabFirst: Bool) async throws {
        let app = SmallApp(page: "<NavigationStack><List><Text>First</Text></List></NavigationStack>")
        let session = try await app.engine.openTab(url: app.address)
        await app.show(FyreView(session: session))
        #expect(await waitUntil { session.hasRenderedBody })
        weak let first = session.store.root
        session.navigate(to: app.nextAddress)
        #expect(await waitUntil { session.navigation.coveredPageCount == 1 && app.shown.pixels != nil })
        weak let second = session.store.root
        let before = try #require(await settledDrawing { app.window?.draw() })

        if closesTabFirst {
            await app.engine.closeTab(session)
            // As in an app that lets the window of a closed tab fade out.
            let after = try #require(await settledDrawing { app.window?.draw() })
            #expect(after.looksLike(before))
        } else {
            app.closeWindow()
            #expect(await waitUntil { app.shown.pixels == nil })
        }
        #expect(first != nil && second != nil && session.store.root != nil && session.navigation.coveredPageCount == 1)

        if closesTabFirst { app.closeWindow() } else { await app.engine.closeTab(session) }
        #expect(await waitUntil { first == nil && second == nil && session.store.root == nil })
        #expect(session.navigation.coveredPageCount == 0)
        #expect(await waitUntil { app.shown.pixels == nil })
        // An app can still ask where the user was.
        #expect(session.navigation.path.last?.url == app.nextAddress)
        await app.engine.shutdown()
    }

    @Test("No view hears that a closed tab gives up its page, because some can still be in the toolbar of a window that closes")
    func silence() async throws {
        let app = SmallApp(page: "<Text>Page</Text>")
        let session = try await app.engine.openTab(url: app.address)
        #expect(await waitUntil { session.navigation.rootEntry != nil })
        session.navigate(to: app.nextAddress)
        #expect(await waitUntil { session.navigation.path.last?.url == app.nextAddress && session.navigation.coveredPageCount == 1 })

        let hasChanged = Mutex(false)
        withObservationTracking {
            _ = (session.store.root, session.store.nodeCount, session.store.navigationContainers)
            _ = (session.navigation.coveredPageCount, session.navigation.path, session.navigation.rootEntry)
        } onChange: {
            hasChanged.withLock { $0 = true }
        }
        await app.engine.closeTab(session)
        #expect(session.store.root == nil && session.navigation.coveredPageCount == 0)
        let hasHeard = hasChanged.withLock { $0 }
        #expect(!hasHeard)
        await app.engine.shutdown()
    }

    @Test("A closed tab hears nothing more from the engine, and tells it nothing more")
    func lateEvents() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let page = FyreSubtreeNode(id: 1, kind: .document, children: [FyreSubtreeNode(id: 2, kind: .element, tagName: "TextField")])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: page)])
        #expect(await waitUntil { session.store.root != nil })
        await engine.closeTab(session)
        #expect(session.store.root == nil)

        let inputs = host.recordedInputs.count
        session.editControl(2, state: .text(value: "Ada"), isFinal: true)
        session.activate(2)
        session.setFocus(2)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: page)])
        // Another tab hears of the engine only after all of this.
        let other = try await engine.openTab()
        host.emitOps(tabID: other.id, ops: [.resetDocument(root: page)])
        #expect(await waitUntil { other.store.root != nil })
        #expect(session.store.root == nil && host.recordedInputs.count == inputs)
        await engine.shutdown()
    }
}

/// An app that shows a tab in a window.
@MainActor
private final class SmallApp {
    let address = URL(string: "https://app.example/")!
    let nextAddress = URL(string: "https://app.example/next")!
    let engine: FyreEngine
    let shown = Shown()
    private(set) var window: HostedWindow<FyreView>?

    init(page: String) {
        let host = LocalVMLMockHost()
        host.registerRoute(address.path, vml: page)
        host.registerRoute(nextAddress.path, vml: "<NavigationStack><List><Text>Second</Text><Picture /></List></NavigationStack>")
        let registry = FyreElementRegistry.standard()
        registry.registerView("Picture") { [shown] in Picture(element: $0, shown: shown) }
        engine = FyreEngine(host: host, registry: registry)
    }

    func show(_ view: FyreView) async {
        let window = HostedWindow(view, size: CGSize(width: 400, height: 400))
        self.window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    func closeWindow() {
        window?.close()
        window = nil
    }
}

/// What the page shows, as long as it is there.
@MainActor
private final class Shown {
    final class Pixels {}

    weak var session: FyreTabSession?
    weak var element: FyreNode?
    weak var pixels: Pixels?
}

/// Holds an object, as a view that has loaded an image does.
private struct Picture: View {
    let element: FyreNode
    let shown: Shown
    @Environment(\.fyreContext) private var context
    @State private var pixels: Shown.Pixels?

    var body: some View {
        Color.red.frame(width: 20, height: 20).onAppear {
            let new = Shown.Pixels()
            pixels = new
            shown.pixels = new
            shown.element = element
            shown.session = context.session
        }
    }
}
#endif
