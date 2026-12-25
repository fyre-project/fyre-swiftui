#if !os(watchOS)
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The engine opens and closes pages while the app is busy, and SwiftUI hears of all of it in the same moment.
///
/// It takes over only the first two or three changes of the path of a stack, and then stays at a wrong page.
@MainActor
@Suite("Several pages at once", .oneAtATime)
struct PagesAtOnceTests {
    enum Pace: CaseIterable {
        /// All in one turn of the main thread.
        case atOnce
        /// Each one as soon as the client knows the one before, and before the next frame.
        case oneByOne
    }

    @Test("When several pages open at once, the last one is on the screen", arguments: [2, 3, 6], Pace.allCases)
    func opens(count: Int, pace: Pace) async throws {
        let tab = try await Tab()
        for number in 1...count { await tab.open(number, pace) }
        #expect(await tab.shows(count))
        await tab.close()
    }

    @Test("When the engine goes back several times at once, the first page is on the screen", arguments: [1, 2, 4])
    func goesBack(count: Int) async throws {
        let tab = try await Tab()
        for number in 1...count { await tab.open(number, .atOnce) }
        #expect(await tab.shows(count))
        await tab.goBack(times: count)
        #expect(await tab.shows(0))
        await tab.close()
    }

    @Test("A page that opens right after other changes of the page is on the screen", arguments: [1, 2, 4], Pace.allCases)
    func opensAfterOtherChanges(count: Int, pace: Pace) async throws {
        let tab = try await Tab()
        // An element that has opened something is a part of the stack from then on, with everything around it.
        tab.set("open", to: "true")
        #expect(await tab.shows(Tab.inside))
        tab.set("open", to: "false")
        #expect(await tab.shows(0))
        for number in 1...count { await tab.addRow(number, pace) }
        await tab.open(1, pace)
        #expect(await tab.shows(1))
        await tab.close()
    }
}

/// A tab in a window. Each of its pages has another color.
@MainActor
private final class Tab {
    /// What the first page can open in front of itself.
    static let inside = 7
    /// The first page, the pages after it, and ``inside``. None is white, as a window without a page is.
    private static let colors: [(red: UInt8, green: UInt8, blue: UInt8)] = [
        (0, 0, 0), (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 255), (0, 255, 255), (128, 128, 128),
    ]
    private static let size = CGSize(width: 400, height: 400)

    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    /// Each change has another animation. SwiftUI takes those with the same one together.
    private var changes = 0

    init() async throws {
        host.registerRoute("/0", vml: """
        <VStack id="page">
            <VStack id="opener" open="false" style="navigationDestination(isPresented: attr(open), destination: :inside)">
                \(Self.color(0))<VStack template="inside">\(Self.color(Self.inside))</VStack>
            </VStack>
            <Text id="text">0</Text>
        </VStack>
        """)
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.url(0))
        window = HostedWindow(FyreView(session: session), size: Self.size)
        window.ignoreSafeArea()
        #expect(await shows(0))
    }

    private static func url(_ number: Int) -> URL { URL(string: "https://fyre.local/\(number)")! }

    private static func color(_ number: Int) -> String {
        let color = colors[number]
        return "<Color red='\(Double(color.red) / 255)' green='\(Double(color.green) / 255)' blue='\(Double(color.blue) / 255)' />"
    }

    // MARK: What the engine does

    /// Opens a page and then changes a text in it, so that the next page comes with another animation.
    func open(_ number: Int, _ pace: PagesAtOnceTests.Pace) async {
        let page = "<VStack id=\"page\">\(Self.color(number))<Text id=\"text\">0</Text></VStack>"
        _ = host.loadVML(page, into: session.id, url: Self.url(number), presentationHint: .push)
        change([.setText(nodeID: node("text")?.children.first?.id ?? 0, text: "\(number)")])
        if pace == .oneByOne { await waitInFrame { self.session.navigation.path.count == number } }
    }

    func addRow(_ number: Int, _ pace: PagesAtOnceTests.Pace) async {
        guard let id = host.allocateNodeID(in: session.id), let page = node("page") else { return }
        let row = FyreSubtreeNode(id: id, kind: .element, tagName: "Spacer")
        change([.insertSubtree(parentID: page.id, previousSiblingID: nil, node: row)])
        if pace == .oneByOne { await waitInFrame { self.session.store.node(for: id) != nil } }
    }

    func set(_ name: String, to value: String) {
        change([.setAttribute(nodeID: node("opener")?.id ?? 0, name: name, value: value)])
    }

    /// Goes back without waiting until the app has heard of it.
    func goBack(times: Int) async {
        let host = host, id = session.id
        await Task.detached { for _ in 0..<times { await host.goBack(tabID: id) } }.value
    }

    private func change(_ ops: [RenderOp]) {
        changes += 1
        _ = host.emitOps(tabID: session.id, ops: ops, animation: ".linear(duration: 0.0\(changes))")
    }

    /// An element of the page that the engine has now.
    private func node(_ id: String) -> FyreSubtreeNode? {
        var nodes = [host.currentRoot(for: session.id)].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.attributes["id"] == id { return node }
            nodes += node.children
        }
        return nil
    }

    /// `waitUntil` would let time pass, and the next frame would come.
    private func waitInFrame(for condition: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(30)
        while !condition(), ContinuousClock.now < end { await Task.yield() }
    }

    // MARK: What is on the screen

    /// Waits until the page with this number is there, and nothing else.
    func shows(_ number: Int) async -> Bool {
        let color = Self.colors[number]
        return await waitUntil {
            #if os(macOS)
            // A bar that comes makes the window larger.
            self.window.window.setContentSize(Self.size)
            #endif
            let part = self.window.draw()?.part(
                ofRowAt: Self.size.height / 2, red: color.red, green: color.green, blue: color.blue
            )
            return part.map { $0.upperBound - $0.lowerBound > Self.size.width * 0.8 } == true
        }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
