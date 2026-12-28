#if !os(watchOS)
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The engine changes the same thing six times before the next frame.
///
/// SwiftUI only runs `onChange` for the first two or three of these changes. `onGeometryChange` leaves out a value that was
/// already there in the same frame. So neither has to tell of the last one.
@MainActor
@Suite("Many changes in one frame", .oneAtATime)
struct ManyChangesTests {
    enum Pace: CaseIterable {
        /// All in one turn of the main thread, as after the app was busy.
        case atOnce
        /// Each one as soon as the views have seen the one before.
        case oneByOne
    }

    /// The last one was there before, and is not the one before it.
    private static let sizes = [30.0, 20, 30, 20, 10, 30]

    @Test("A text control shows the last text", arguments: ["TextField", "SecureField", "TextEditor"], Pace.allCases)
    func texts(control: String, pace: Pace) async throws {
        #if os(tvOS)
        guard control != "TextEditor" else { return }
        #endif
        let page = try await Page(#"<VStack id="page"><Text>Page</Text><\#(control) id="it" value="0" /></VStack>"#)
        await page.updateSixTimes(pace) {
            .setControlState(nodeID: page.id("it"), state: .text(value: "\($0)"), acknowledgedEditRevision: 0)
        }
        #expect(await waitUntil { page.typedText == "6" }, "\(page.typedText ?? "nothing")")
        await page.close()
    }

    @Test("The engine knows the last text", arguments: ["Text", "HStack"], Pace.allCases)
    func textsForTheEngine(tag: String, pace: Pace) async throws {
        // All digits have the same width. An element that changes its size tells the engine everything again.
        let page = try await Page(#"<VStack id="page" style="monospaced()"><\#(tag) id="it">text 0</\#(tag)></VStack>"#)
        let text = page.id("it") + 1
        // A `Text` tells what is inside of it.
        let element = tag == "Text" ? page.id("it") : text
        #expect(await waitUntil { page.knownText(of: element) == "text 0" })
        await page.updateSixTimes(pace) { .setText(nodeID: text, text: "text \($0)") }
        #expect(await waitUntil { page.knownText(of: element) == "text 6" }, "\(page.knownText(of: element) ?? "nothing")")
        await page.close()
    }

    @Test("An image comes from the last address", arguments: Pace.allCases)
    func images(pace: Pace) async throws {
        // One pixel each.
        let red = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AP8AAAMBAQCNHeWCAAAAAElFTkSuQmCC"
        let blue = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAAA/wEDAQB8wnTbAAAAAElFTkSuQmCC"
        func address(_ step: Int) -> String { "https://app.example/\(step).png" }
        let files = (0...6).map { (address($0), Data(base64Encoded: $0 == 6 ? blue : red) ?? Data()) }
        let page = try await Page("""
        <VStack id="page"><Text>Page</Text><AsyncImage id="it" url="\(address(0))" style="resizable()" /></VStack>
        """, files: Dictionary(uniqueKeysWithValues: files))
        await page.updateSixTimes(pace) { .setAttribute(nodeID: page.id("it"), name: "url", value: address($0)) }
        let isBlue = await waitUntil {
            page.window.draw()?.part(ofRowAt: 100, red: 0, green: 0, blue: 255) == 0...Page.size.width
        }
        #expect(isBlue)
        await page.close()
    }

    @Test("A scroll view is where the last command says, and the engine knows it", arguments: Pace.allCases)
    func scrollCommands(pace: Pace) async throws {
        let page = try await Page("""
        <ScrollView id="it"><ZStack id="page"><Rectangle id="box" style="frame(width: 10, height: 5000)" /></ZStack></ScrollView>
        """)
        #expect(await waitUntil { page.frame(of: "box")?.height == 5000 })
        let start = try #require(page.frame(of: "box")?.y)
        await page.updateSixTimes(pace) { .scrollTo(nodeID: page.id("it"), x: 0, y: Self.sizes[$0 - 1] * 10) }
        #expect(await waitUntil { page.scrollOffset(of: "it") == 300 }, "\(page.scrollOffset(of: "it") ?? -1)")
        #expect(await waitUntil { page.frame(of: "box")?.y == start - 300 }, "\(page.frame(of: "box")?.y ?? -1) from \(start)")
        await page.close()
    }

    /// The client scrolls once more as long as the view says that it is still at its start. If SwiftUI has scrolled by then, and only not said so
    /// yet, it misses the next command. It also misses one that comes before the end of an animation, like the way back here.
    @Test("A command to scroll is not lost, however soon after another one it comes", arguments: [0, 3, 8], [false, true])
    func quickScrollCommands(milliseconds: Int, isSmooth: Bool) async throws {
        let page = try await Page("""
        <ScrollView id="it"><ZStack id="page"><Rectangle id="box" style="frame(width: 10, height: 5000)" /></ZStack></ScrollView>
        """)
        #expect(await waitUntil { page.frame(of: "box")?.height == 5000 })
        var isOnTheWay = false
        for round in 1...10 {
            await page.scroll("it", to: 100)
            page.beBusy(for: .milliseconds(milliseconds))
            await page.scroll("it", to: 300, isSmooth: isSmooth)
            let isThere = await waitUntil {
                let offset = page.scrollOffset(of: "it") ?? 0
                if offset > 101, offset < 299 { isOnTheWay = true }
                return offset == 300
            }
            #expect(isThere, "\(page.scrollOffset(of: "it") ?? -1) in round \(round)")
            await page.scroll("it", to: 0)
            let isBack = await waitUntil { page.scrollOffset(of: "it") == 0 }
            #expect(isBack, "\(page.scrollOffset(of: "it") ?? -1) in round \(round)")
            guard isThere, isBack else { break }
        }
        #expect(isOnTheWay == isSmooth)
        await page.close()
    }

    /// SwiftUI alone would tell only of the first two.
    @Test("The engine knows the last length of what a scroll view holds", arguments: Pace.allCases)
    func lengthsOfAPage(pace: Pace) async throws {
        let page = try await Page("""
        <ScrollView id="it"><ZStack id="page"><Rectangle id="box" style="frame(width: 10, height: 1000)" /></ZStack></ScrollView>
        """)
        #expect(await waitUntil { page.scrollLength(of: "it") == 1000 })
        await page.updateSixTimes(pace) { step in
            .setAttribute(nodeID: page.id("box"), name: "style", value: "frame(width: 10, height: \(Self.sizes[step - 1] * 100))")
        }
        #expect(await waitUntil { page.scrollLength(of: "it") == 3000 }, "\(page.scrollLength(of: "it") ?? -1)")
        await page.close()
    }

    @Test("The engine knows the last size of an element", arguments: Pace.allCases)
    func sizesOfAnElement(pace: Pace) async throws {
        let page = try await Page(#"<VStack id="page"><Rectangle id="it" style="frame(width: 40, height: 40)" /></VStack>"#)
        #expect(await waitUntil { page.frame(of: "it")?.width == 40 })
        await page.updateSixTimes(pace) { step in
            .setAttribute(nodeID: page.id("it"), name: "style", value: "frame(width: \(Self.sizes[step - 1]), height: 40)")
        }
        #expect(await waitUntil { page.frame(of: "it")?.width == 30 }, "\(page.frame(of: "it")?.width ?? -1)")
        await page.close()
    }

    @Test("The engine knows the last size that the app gives the page", arguments: Pace.allCases)
    func sizesOfThePage(pace: Pace) async throws {
        let page = try await Page(#"<VStack id="page"><Text>Page</Text></VStack>"#)
        #expect(await waitUntil { page.sizeForTheEngine?.width == 200 })
        await page.resizeSixTimes(pace, to: Self.sizes.map { 100 + CGFloat($0) })
        let isRight = await waitUntil { page.sizeForTheEngine?.width == 130 && page.sizeForTheEngine?.height == 130 }
        #expect(isRight, "\(page.sizeForTheEngine.map { "\($0)" } ?? "nothing")")
        await page.close()
    }

    #if os(macOS) || os(iOS) || os(visionOS)
    @Test("The last field that the engine names has the focus", arguments: Pace.allCases)
    func focus(pace: Pace) async throws {
        let fields = (0...6).map { #"<TextField id="field \#($0)" prompt="\#($0)" value="" />"# }.joined()
        let page = try await Page(#"<VStack id="page">\#(fields)</VStack>"#)
        await page.updateSixTimes(pace) { .setFocus(nodeID: page.id("field \($0)")) }
        #expect(await waitUntil { page.fieldWithFocus == "6" }, "\(page.fieldWithFocus ?? "none")")
        await page.close()
    }
    #endif

    #if os(macOS) || os(iOS)
    @Test("A search field shows the last text", arguments: Pace.allCases)
    func searches(pace: Pace) async throws {
        let page = try await Page("""
        <NavigationStack><VStack id="page" query="0" style="searchable(text: attr(query))"><Text>Page</Text></VStack></NavigationStack>
        """)
        await page.updateSixTimes(pace) { .setAttribute(nodeID: page.id("page"), name: "query", value: "\($0)") }
        #expect(await waitUntil { page.typedText == "6" }, "\(page.typedText ?? "nothing")")
        await page.close()
    }
    #endif

    #if os(macOS)
    @Test("A split view has the columns that the last change names", arguments: Pace.allCases, [
        ["doubleColumn", "all", "doubleColumn", "all", "doubleColumn", "detailOnly"],
        ["detailOnly", "all", "detailOnly", "all", "detailOnly", "all"],
        ["all", "detailOnly", "all", "detailOnly", "all", "detailOnly"],
    ])
    func columns(pace: Pace, values: [String]) async throws {
        let page = try await Page("""
        <NavigationSplitView id="it" columnVisibility="automatic">
            <Text template="sidebar">Sidebar</Text><VStack id="page" template="detail"><Text>Detail</Text></VStack>
        </NavigationSplitView>
        """, width: 600)
        #expect(await waitUntil { page.isSidebarHidden == false })
        await page.updateSixTimes(pace) {
            .setAttribute(nodeID: page.id("it"), name: "columnVisibility", value: values[$0 - 1])
        }
        let isHidden = values.last == "detailOnly"
        #expect(await waitUntil { page.isSidebarHidden == isHidden })
        #expect(await waitUntilStill { page.isSidebarHidden } == isHidden)
        await page.close()
    }
    #endif
}

/// Which of the changes the views of a page have seen last.
@MainActor
private final class Seen {
    var step: String?
}

/// An element that shows nothing, and changes with every step.
private struct Witness: View {
    static let id: FyreNodeID = 1000
    let node: FyreNode
    let seen: Seen

    var body: some View {
        let _ = seen.step = node.attributes["step"]
        Color.clear.frame(width: 0, height: 0)
    }
}

/// The space that an app gives a page.
@MainActor
@Observable
private final class Space {
    var side: CGFloat?
    @ObservationIgnored var shownSide: CGFloat?
}

private struct App: View {
    let session: FyreTabSession
    let space: Space

    var body: some View {
        let _ = space.shownSide = space.side
        FyreView(session: session).frame(width: space.side, height: space.side)
    }
}

/// A page in a window, with an engine that follows everything on it. It finds its elements by their `id`.
@MainActor
private final class Page {
    static let size = CGSize(width: 200, height: 200)

    let window: HostedWindow<App>
    private let space = Space()
    private let seen = Seen()
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    /// The images of the page are in `files`, by their addresses.
    init(_ vml: String, width: CGFloat = Page.size.width, files: [String: Data] = [:]) async throws {
        FileServer(files: files).serve(host)
        let registry = FyreElementRegistry.standard()
        registry.registerView("Witness") { [seen] in Witness(node: $0, seen: seen) }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        let size = CGSize(width: width, height: Page.size.height)
        let window = HostedWindow(App(session: session, space: space), size: size)
        self.window = window
        window.ignoreSafeArea()
        #expect(await settledDrawing { window.hasAppeared ? window.draw() : nil } != nil)
    }

    func id(_ name: String) -> FyreNodeID {
        all([session.store.root].compactMap(\.self), \.children).first { $0.explicitID == name }?.id ?? 0
    }

    /// Makes six changes before the next frame. The element with the id `page` gets one more child for that.
    func updateSixTimes(_ pace: ManyChangesTests.Pace, _ op: (Int) -> RenderOp) async {
        let witness = FyreSubtreeNode(id: Witness.id, kind: .element, tagName: "Witness", attributes: ["step": "0"])
        host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: id("page"), previousSiblingID: nil, node: witness)])
        #expect(await waitUntil { self.seen.step == "0" })
        for step in 1...6 {
            // SwiftUI takes changes in the same animation together.
            host.emitOps(
                tabID: session.id,
                ops: [op(step), .setAttribute(nodeID: Witness.id, name: "step", value: "\(step)")],
                animation: pace == .atOnce ? ".linear(duration: 0.0\(step))" : nil
            )
            if pace == .oneByOne { await waitInFrame { self.seen.step == "\(step)" } }
        }
        #expect(await waitUntil { self.seen.step == "6" })
    }

    /// Sends a command, and waits until the view has taken it.
    func scroll(_ name: String, to offset: Double, isSmooth: Bool = false) async {
        let last = session.lastScrollCommandID
        host.emitOps(tabID: session.id, ops: [.scrollTo(nodeID: id(name), x: 0, y: offset, animated: isSmooth)])
        await waitInFrame { self.session.lastScrollCommandID > last && self.session.scrollCommands.isEmpty }
    }

    /// The app does something else, and nothing on the screen can change.
    func beBusy(for duration: Duration) {
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {}
    }

    /// Lets the app change the size of the page six times before the next frame.
    func resizeSixTimes(_ pace: ManyChangesTests.Pace, to sides: [CGFloat]) async {
        for (step, side) in sides.enumerated() {
            var transaction = Transaction()
            // SwiftUI takes changes in the same transaction together.
            transaction.disablesAnimations = pace == .atOnce && step.isMultiple(of: 2)
            withTransaction(transaction) { space.side = side }
            if pace == .oneByOne { await waitInFrame { self.space.shownSide == side } }
        }
    }

    /// `waitUntil` would let time pass, and the next frame would come.
    private func waitInFrame(for condition: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(30)
        while !condition(), ContinuousClock.now < end { await Task.yield() }
    }

    // MARK: What the engine knows

    func knownText(of id: FyreNodeID) -> String? { session.geometry.renderedText(for: id) }
    func frame(of name: String) -> FyreRect? { session.geometry.layoutBox(for: id(name)) }
    func scrollOffset(of name: String) -> Double? { session.geometry.scrollPosition(for: id(name))?.offsetY }
    func scrollLength(of name: String) -> Double? { session.geometry.scrollPosition(for: id(name))?.contentHeight }
    var sizeForTheEngine: FyreViewportMetrics? { host.viewport(for: session.id) }

    // MARK: What the window shows

    #if os(macOS)
    /// The prompt of the field that has the focus.
    var fieldWithFocus: String? {
        ((window.window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString
    }

    /// The text of the first text control or search field.
    var typedText: String? {
        views(NSTextField.self).first(where: \.isEditable)?.stringValue ?? views(NSTextView.self).first?.string
    }

    var isSidebarHidden: Bool? { views(NSSplitView.self).first?.arrangedSubviews.first?.isHidden }

    private func views<View: NSView>(_ type: View.Type) -> [View] {
        all([window.window.contentView?.superview].compactMap(\.self), \.subviews).compactMap { $0 as? View }
    }
    #else
    /// The prompt of the field that has the focus.
    var fieldWithFocus: String? { views(UITextField.self).first(where: \.isFirstResponder)?.placeholder }

    /// The text of the first text control or search field.
    var typedText: String? { views(UITextField.self).first?.text ?? views(UITextView.self).first?.text }

    private func views<View: UIView>(_ type: View.Type) -> [View] {
        all([window.window], \.subviews).compactMap { $0 as? View }
    }
    #endif

    /// These and everything inside them.
    private func all<Item>(_ items: [Item], _ inside: (Item) -> [Item]) -> [Item] {
        items + items.flatMap { all(inside($0), inside) }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
