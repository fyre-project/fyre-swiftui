#if !os(watchOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import Observation
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A page on a sheet opens the next one on another sheet, or as a cover. SwiftUI shows both, and closing the one in front leads back to the
/// first one (#424).
@MainActor
@Suite("Sheets in front of each other", .oneAtATime)
struct SheetOnSheetTests {
    enum Kind: CaseIterable {
        case sheet, cover

        var hint: FyrePresentationHint { self == .sheet ? .sheet : .fullScreenCover }

        /// A Mac has no covers. The client shows a sheet in its place.
        static var ofSystem: [Kind] {
            #if os(macOS)
            [.sheet]
            #else
            allCases
            #endif
        }
    }

    // MARK: - Next to SwiftUI

    /// Goes through the same steps with a page and with an app in SwiftUI. Each step returns what the user sees after it.
    private func run(_ app: some AppWithPages, first: Kind, second: Kind) async throws -> [Drawing?] {
        // If this never comes, no other step can be right, and each of them would wait half a minute for that.
        try #require(await app.shows([[0]]))
        app.open([first])
        #expect(await app.shows([[0], [1]]))
        let page = try #require(app.places.view(of: 1)), before = await app.draw()

        app.open([second])
        #expect(await app.shows([[0], [1], [2]]))
        let both = await app.draw()
        app.places.dismiss(2)
        #expect(await app.shows([[0], [1]]))
        #expect(app.places.view(of: 1) === page)
        let after = await app.draw()

        // It also comes the next time, and the first page can close with everything in front of it.
        app.open([second])
        #expect(await app.shows([[0], [1], [2]]))
        #expect(app.places.view(of: 1) === page)
        app.closeAll()
        #expect(await app.shows([[0]]))
        app.open([first])
        #expect(await app.shows([[0], [1]]))
        app.places.dismiss(1)
        #expect(await app.shows([[0]]))
        await app.close()
        return [before, both, after]
    }

    @Test("Closing the one in front leads back to the one below, as in SwiftUI", arguments: Kind.ofSystem, Kind.ofSystem)
    func besideSwiftUI(first: Kind, second: Kind) async throws {
        let expected = try await run(StockApp(), first: first, second: second)
        let pictures = try await run(try await PagesOfEngine(), first: first, second: second)
        for (step, (picture, expected)) in zip(pictures, expected).enumerated() {
            #if os(macOS)
            guard let expected else { continue }
            #else
            let expected = try #require(expected)
            #endif
            #expect(!expected.isBlank, "Step \(step + 1) drew nothing")
            let picture = try #require(picture)
            guard !picture.looksLike(expected) else { continue }
            Issue.record("Step \(step + 1) differs by \(picture.difference(from: expected))")
            for (drawing, name) in [(picture, "client"), (expected, "swiftui")] {
                if let png = drawing.png { Attachment.record(png, named: "\(first)-\(second)-\(step + 1)-\(name).png") }
            }
        }
        if expected.count >= 2, let before = expected[0], let both = expected[1] {
            #expect(!before.looksLike(both), "Both steps drew the same picture")
        }
    }

    // MARK: - What a Page Can Do

    @Test("If both come at the same time, both are there", arguments: Kind.allCases, Kind.allCases)
    func atOnce(first: Kind, second: Kind) async throws {
        let app = try await PagesOfEngine()
        #expect(await app.shows([[0]]))
        for _ in 1...2 {
            app.open([first, second])
            #expect(await app.shows([[0], [1], [2]]))
            app.places.dismiss(2)
            #expect(await app.shows([[0], [1]]))
            app.places.dismiss(1)
            #expect(await app.shows([[0]]))
        }
        #if os(macOS)
        #expect(app.places.made == [0: 1, 1: 2, 2: 2])
        #endif
        await app.close()
    }

    @Test("A page that is still on its way has its own sheet in front, and leaves the one below as it is", arguments: Kind.allCases, Kind.allCases)
    func pageOnItsWay(first: Kind, second: Kind) async throws {
        let app = try await PagesOfEngine()
        app.open([first])
        #expect(await app.shows([[0], [1]]))
        let page = try #require(app.places.view(of: 1))
        app.load(second)
        #expect(await app.shows([[0], [1], []], isOnItsWay: true))
        app.session.leaveNextScreen()
        #expect(await app.shows([[0], [1]]))

        app.load(second)
        #expect(await app.shows([[0], [1], []], isOnItsWay: true))
        app.answer()
        #expect(await app.shows([[0], [1], [2]]))
        #expect(app.places.view(of: 1) === page)
        app.places.dismiss(2)
        #expect(await app.shows([[0], [1]]))
        #expect(app.places.view(of: 1) === page)
        app.places.dismiss(1)
        #expect(await app.shows([[0]]))
        await app.close()
    }

    @Test("A question of a script comes in front of all of them, and each one is still there after it")
    func question() async throws {
        let app = try await PagesOfEngine()
        app.open([.sheet])
        #expect(await app.shows([[0], [1]]))
        app.open([.sheet])
        #expect(await app.shows([[0], [1], [2]]))
        for (id, pages) in [(1, [[0], [1], [2]]), (2, [[0], [1]])] {
            app.host.emitDialog(FyreDialogRequest(
                id: UInt64(id), tabID: app.session.id, origin: "https://app.example", kind: .alert(message: "Saved")
            ))
            #expect(await app.shows(pages + [[]]))
            app.session.respondToDialog(requestID: UInt64(id), response: .accepted(text: nil))
            #expect(await app.shows(pages))
            app.places.dismiss(pages.count - 1)
            #expect(await app.shows(pages.dropLast()))
        }
        await app.close()
    }

    @Test("The history goes over several of them, back and forward")
    func history() async throws {
        let app = try await PagesOfEngine()
        app.open([.sheet])
        #expect(await app.shows([[0], [1]]))
        app.open([.sheet])
        #expect(await app.shows([[0], [1], [2]]))
        app.session.goBack()
        #expect(await app.shows([[0], [1]]))
        app.session.goForward()
        #expect(await app.shows([[0], [1], [2]]))
        app.session.goHistory(delta: -2)
        #expect(await app.shows([[0]]))
        app.session.goForward()
        #expect(await app.shows([[0], [1]]))
        app.session.goForward()
        #expect(await app.shows([[0], [1], [2]]))
        #if os(macOS)
        #expect(app.places.made == [0: 1, 1: 2, 2: 3])
        #endif
        app.closeAll()
        #expect(await app.shows([[0]]))
        await app.close()
    }
}

// MARK: - Two Apps

/// The first page has the number 0, and each one that opens has the next number.
@MainActor
private protocol AppWithPages {
    associatedtype Content: View
    var window: HostedWindow<Content> { get }
    var places: Places { get }
    /// Whether the app itself knows that the user is on this page.
    func isOn(_ page: Int) -> Bool
    /// Opens these pages at once, each one in front of the one before.
    func open(_ kinds: [SheetOnSheetTests.Kind])
    /// Goes back to the first page without a tap of the user.
    func closeAll()
    func close() async
}

extension AppWithPages {
    /// Waits until exactly these pages are open, from the window to what is in front of everything else. A dialog, and a page that is still on
    /// its way, are empty.
    func shows(_ pages: [[Int]], isOnItsWay: Bool = false) async -> Bool {
        let last = pages.last { !$0.isEmpty }?.last ?? 0
        return await waitUntil { window.layout(); return levels == pages && isAtRest && isOn(last) }
    }

    #if os(macOS)
    private var levels: [[Int]] {
        sequence(first: window.window as NSWindow, next: \.attachedSheet).map { level in places.pages { $0.window === level } }
    }
    private var isAtRest: Bool { true }

    /// Each sheet is a window of its own, so there is no picture of all of them.
    func draw() async -> Drawing? { nil }
    #else
    private var controllers: [UIViewController] { Array(sequence(first: window.hosting as UIViewController, next: \.presentedViewController)) }
    private var levels: [[Int]] { controllers.map { level in places.pages { $0.isDescendant(of: level.view) } } }
    private var isAtRest: Bool { !controllers.contains { $0.isBeingPresented || $0.isBeingDismissed } && hasFocus }

    /// On an Apple TV, something in what is in front has to have the focus, or the first press on the remote would be lost.
    private var hasFocus: Bool {
        #if os(tvOS)
        guard let front = controllers.last else { return false }
        // A page that is still on its way has no button yet.
        let hasButton = front is UIAlertController || !places.pages { $0.isDescendant(of: front.view) }.isEmpty
        // A button of SwiftUI is no view. What has the focus only says around what it is.
        return !hasButton || UIFocusSystem.focusSystem(for: window.window)?.focusedItem.map(front.contains) == true
        #else
        true
        #endif
    }

    func draw() async -> Drawing? { await settledDrawing { window.draw() } }
    #endif
}

/// The same in SwiftUI alone.
@MainActor
private final class StockApp: AppWithPages {
    @MainActor
    @Observable
    final class Model {
        var open: [SheetOnSheetTests.Kind] = []
    }

    private struct Page: View {
        let number: Int
        let model: Model
        let places: Places

        private func isOpen(_ kind: SheetOnSheetTests.Kind) -> Binding<Bool> {
            // On iOS, SwiftUI also says this of a sheet that has closed with the one below it.
            Binding { model.open.dropFirst(number).first == kind } set: { if !$0 { model.open = Array(model.open.prefix(number)) } }
        }

        var body: some View {
            SwiftUI.VStack {
                SwiftUI.Text("Page \(number)")
                SwiftUI.Button("Save") {}
                Place(number: number, places: places)
            }
            .frame(width: Places.pageSize.width, height: Places.pageSize.height)
            .sheet(isPresented: isOpen(.sheet)) { Page(number: number + 1, model: model, places: places) }
            #if !os(macOS)
            .fullScreenCover(isPresented: isOpen(.cover)) { Page(number: number + 1, model: model, places: places) }
            #endif
        }
    }

    private struct Root: View {
        let page: Page
        var body: some View { page }
    }

    let places = Places()
    private let model = Model()
    let window: HostedWindow<AnyView>

    init() {
        window = HostedWindow(AnyView(Root(page: Page(number: 0, model: model, places: places))), size: Places.size)
    }

    func isOn(_ page: Int) -> Bool { model.open.count == page }
    func open(_ kinds: [SheetOnSheetTests.Kind]) { model.open += kinds }
    func closeAll() { model.open = [] }
    func close() async { window.close() }
}

/// The pages of an engine, with a history.
@MainActor
private final class PagesOfEngine: AppWithPages {
    let places = Places()
    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let request = Mutex<UInt64?>(nil)

    init() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Place") { [places] in Place(number: Int($0.attributes["number"] ?? "") ?? -1, places: places) }
        host.registerRoute("/0", vml: Self.page(0))
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab(url: Self.url(0))
        window = HostedWindow(FyreView(session: session), size: Places.size)
    }

    private static func url(_ page: Int) -> URL { URL(string: "https://app.example/\(page)")! }
    private static func page(_ number: Int) -> String {
        """
        <VStack style="frame(width: \(Int(Places.pageSize.width)), height: \(Int(Places.pageSize.height)))">
            <Text>Page \(number)</Text><Button>Save</Button><Place number="\(number)" />
        </VStack>
        """
    }

    /// The page that the engine has now.
    private var page: Int { session.pageURL.flatMap { Int($0.lastPathComponent) } ?? -1 }

    func isOn(_ page: Int) -> Bool {
        let navigation = session.navigation
        return self.page == page && navigation.activeURL == Self.url(page) && !session.page(for: navigation.topEntry).isFrozen
    }

    func open(_ kinds: [SheetOnSheetTests.Kind]) {
        for (number, kind) in zip((page + 1)..., kinds) {
            host.loadVML(Self.page(number), into: session.id, url: Self.url(number), presentationHint: kind.hint)
        }
    }

    /// Opens the next page as a link does, but the server takes its time.
    func load(_ kind: SheetOnSheetTests.Kind) {
        let url = Self.url(page + 1)
        host.registerDynamicRoute(url.path) { [weak self] request in
            self?.request.withLock { $0 = request.id }
            return .later
        }
        session.navigate(to: url, presentationHint: kind.hint)
    }

    func answer() {
        let id = request.withLock(\.self)
        #expect(id != nil, "The engine has asked for nothing")
        if let id { host.sendAnswer(.vml(Self.page(page + 1)), to: id) }
    }

    func closeAll() { session.goHistory(delta: -page) }

    func close() async {
        #expect(session.debugDiagnostics.isEmpty)
        window.close()
        await engine.shutdown()
    }
}

// MARK: - Where the Pages Are

/// Knows the view of each page, and how its user closes it.
@MainActor
private final class Places {
    #if os(macOS)
    typealias PlatformView = NSView
    #else
    typealias PlatformView = UIView
    #endif

    static var size: CGSize {
        #if os(iOS) || os(tvOS)
        sceneOfApp.screen.bounds.size
        #else
        CGSize(width: 400, height: 400)
        #endif
    }

    /// On an Apple TV, a sheet is as large as its page. So a page is larger than its content, and has no half points, which nobody rounds alike.
    static let pageSize = CGSize(width: 300, height: 300)

    private final class Weak {
        weak var view: PlatformView?
        init(_ view: PlatformView) { self.view = view }
    }

    private var views: [Int: Weak] = [:]
    /// How often SwiftUI has built each page. On a Mac, a sheet that has closed must not build the next one once more: there, SwiftUI keeps its
    /// views, and still updates them.
    private(set) var made: [Int: Int] = [:]
    private var actions: [Int: DismissAction] = [:]

    func add(_ view: PlatformView, of page: Int) {
        views[page] = Weak(view)
        made[page, default: 0] += 1
    }
    func add(_ action: DismissAction, of page: Int) { actions[page] = action }

    /// SwiftUI makes another one if it builds the page again.
    func view(of page: Int) -> PlatformView? { views[page]?.view }

    /// The numbers of the pages that are there.
    func pages(where isThere: (PlatformView) -> Bool) -> [Int] { views.filter { $0.value.view.map(isThere) == true }.keys.sorted() }

    /// The user closes this page, for example with a button on it that says "Cancel".
    func dismiss(_ page: Int) {
        #expect(actions[page] != nil, "There is no page \(page)")
        actions[page]?()
    }
}

/// An invisible view on a page.
private struct Place: View {
    let number: Int
    let places: Places

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _ = places.add(dismiss, of: number)
        PlatformPlace(number: number, places: places).frame(width: 10, height: 10)
    }
}

#if os(macOS)
private struct PlatformPlace: NSViewRepresentable {
    let number: Int
    let places: Places

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        places.add(view, of: number)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
private struct PlatformPlace: UIViewRepresentable {
    let number: Int
    let places: Places

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        places.add(view, of: number)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
#endif
#endif
