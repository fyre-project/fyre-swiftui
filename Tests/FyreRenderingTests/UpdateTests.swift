#if !os(watchOS)
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Updates that come right after each other, as the app gets them when it was busy. SwiftUI has shown none of them yet
/// when the last one comes.
@MainActor
@Suite("Updates that come together", .oneAtATime)
struct UpdateTests {
    enum Change: CaseIterable {
        case text, symbol, style, child, removal
    }

    /// The first update makes SwiftUI build the stack again, and the second one changes something in it.
    @Test("The screen shows what both of two updates have changed", arguments: Change.allCases, [
        [nil, ".linear(duration: 0.1)"],
        [".linear(duration: 0.1)", nil],
        [".linear(duration: 0.1)", ".linear(duration: 0.2)"],
        [nil, nil],
    ])
    func twoUpdates(change: Change, animations: [String?]) async throws {
        let page = try await Page("""
        <VStack id="stack">
            <Text id="text">one</Text>
            <Image id="symbol" systemName="star" />
            <VStack id="box"><Text id="last">last</Text></VStack>
        </VStack>
        """)
        page.update([.setAttribute(nodeID: page.id("stack"), name: "style", value: "bold().foregroundStyle(.red)")], animations[0])
        let op: RenderOp = switch change {
        case .text: .setText(nodeID: page.id("text") + 1, text: "two two two")
        case .symbol: .setAttribute(nodeID: page.id("symbol"), name: "systemName", value: "heart.fill")
        case .style: .setAttribute(nodeID: page.id("box"), name: "style", value: "padding(20)")
        case .child: .insertSubtree(parentID: page.id("box"), previousSiblingID: nil, node: Page.text("new"))
        case .removal: .removeNode(nodeID: page.id("last"))
        }
        page.update([op], animations[1])
        try await page.expectMatch {
            VStack {
                Text(change == .text ? "two two two" : "one")
                Image(systemName: change == .symbol ? "heart.fill" : "star")
                VStack {
                    if change == .child { Text("new") }
                    if change != .removal { Text("last") }
                }
                .padding(change == .style ? 20 : 0)
            }
            .bold()
            .foregroundStyle(.red)
        }
        await page.close()
    }

    /// A rule for `:focus` or `:target` can begin or stop to apply while somebody types. If SwiftUI built the field again, it would lose its cursor, and
    /// on macOS 26 also the keyboard (#445).
    @Test("The style of a text comes and goes, and the field stays the same view", arguments: TextStyle.allCases)
    func fieldStays(style: TextStyle) async throws {
        let page = try await Page(#"<VStack id="stack"><TextField id="field" value="Ada" /></VStack>"#)
        let field = try #require(page.field)
        for (name, value) in [("field", style.rawValue), ("field", ""), ("stack", style.rawValue), ("stack", "")] {
            page.update([.setAttribute(nodeID: page.id(name), name: "style", value: value)], nil)
            _ = await settledDrawing { page.window.draw() }
            #expect(page.node(name)?.attributes["style"] == value)
            #expect(page.field === field, "After '\(value)' on the \(name)")
        }
        await page.close()
    }

    enum LaterStyle: String, CaseIterable {
        case padding = "padding(1.25)", usualPadding = "padding()", frame = "frame(width: 150)", flexibleFrame = "padding(0.7).frame(maxWidth: .infinity)"
        case scale = "padding(1.3).scaleEffect(1.2)", none = ""

        @ViewBuilder
        func apply(to view: some View) -> some View {
            switch self {
            case .padding: view.padding(1.25)
            case .usualPadding: view.padding()
            case .frame: view.frame(width: 150)
            case .flexibleFrame: view.padding(0.7).frame(maxWidth: .infinity)
            case .scale: view.padding(1.3).scaleEffect(1.2)
            case .none: view
            }
        }
    }

    /// Around a field is always room for a scale, with which SwiftUI moves a view to a whole pixel (#453).
    @Test("A later style puts everything where SwiftUI has it, at once", arguments: LaterStyle.allCases)
    func placesAfterLaterStyle(style: LaterStyle) async throws {
        let page = try await Page("""
        <VStack alignment="leading" spacing="0.41">
            <Text>Above</Text>
            <VStack id="stack" alignment="leading" spacing="3.63" style="opacity(0.9)">
                <Text>Name</Text><HStack alignment="top" spacing="2.3"><Text>First</Text><TextField id="field" value="Ada" /></HStack>
            </VStack>
            <Text>Below</Text>
        </VStack>
        """)
        let field = try #require(page.field)
        var drawings = [page.window.draw()]
        page.update([.setAttribute(nodeID: page.id("stack"), name: "style", value: style.rawValue)], nil)
        #expect(await waitUntil { page.node("stack")?.attributes["style"] == style.rawValue })
        _ = await settledDrawing {
            let drawing = page.window.draw()
            if drawing != drawings.last { drawings.append(drawing) }
            return drawing
        }
        // Before and after. In between, nothing stands at a third place.
        #expect(drawings.count == 2)
        let isSameField = page.field === field
        // There is no spare slot for a flexible frame.
        #expect(isSameField == (style != .flexibleFrame))
        try await page.expectMatch {
            VStack(alignment: .leading, spacing: 0.41) {
                Text("Above")
                style.apply(to: VStack(alignment: .leading, spacing: 3.63) {
                    Text("Name")
                    HStack(alignment: .top, spacing: 2.3) {
                        Text("First")
                        TextField("", text: .constant("Ada"))
                    }
                })
                Text("Below")
            }
        }
        await page.close()
    }

    enum Touch: CaseIterable {
        case none
        #if os(iOS) || os(visionOS)
        case touched, up, aBitUp, upAndBack, held
        #endif

        @MainActor
        func happens(in window: HostedWindow<some View>) {
            #if os(iOS) || os(visionOS)
            switch self {
            case .none: break
            case .touched: window.drag(by: [])
            case .up: window.drag(by: [40, 60])
            case .aBitUp: window.drag(by: [8])
            case .upAndBack: window.drag(by: [40, 60, -60, -40])
            case .held: window.drag(by: [], andHold: true)
            }
            #endif
        }
    }

    /// On version 26, SwiftUI forgets the start of a page as soon as somebody listens to its position (#441).
    @Test("With a new row at its end, a page does what the same view in SwiftUI does", arguments: ["", ", for: .initialOffset"], Touch.allCases)
    func rowAtEnd(role: String, touch: Touch) async throws {
        let model = Rows()
        let view = HostedWindow(EndingRows(model: model, isOnlyStart: !role.isEmpty), size: CGSize(width: 200, height: 200))
        #expect(await waitUntil { view.placeFromEnd == 0 })
        let rows = (0..<model.count).map { "<Text id='row-\($0)'>Row \($0)</Text>" }.joined()
        let page = try await Page("<ScrollView style='defaultScrollAnchor(.bottom\(role))'><VStack id='rows'>\(rows)</VStack></ScrollView>")
        #expect(await waitUntil { page.window.placeFromEnd == 0 })
        // Until then, the bar of a new page can still move it.
        _ = await settledDrawing(patience: .milliseconds(300)) { page.window.draw() }

        touch.happens(in: view)
        touch.happens(in: page.window)
        _ = await settledDrawing { page.window.draw() }
        #expect(page.window.placeFromEnd == view.placeFromEnd)
        for number in 40...41 {
            model.count += 1
            let last = page.node("rows")?.children.last?.id
            let row = Page.text("Row \(number)", id: 100 + 2 * FyreNodeID(number))
            page.update([.insertSubtree(parentID: page.id("rows"), previousSiblingID: last, node: row)], nil)
            #expect(await waitUntil { page.node("rows")?.children.count == model.count })
            // Both have to come to rest first.
            _ = await settledDrawing(patience: .milliseconds(300)) { view.draw() }
            _ = await settledDrawing(patience: .milliseconds(300)) { page.window.draw() }
            #expect(page.window.placeFromEnd == view.placeFromEnd, "row \(number)")
        }
        view.close()
        await page.close()
    }

    @Test("When a script has scrolled a page away from its end, a new row does not bring it back", arguments: [
        "", ", for: .initialOffset",
    ], [true, false])
    func rowAfterCommand(role: String, scrollsToRow: Bool) async throws {
        let rows = (0..<40).map { "<Text id='row-\($0)'>Row \($0)</Text>" }.joined()
        let page = try await Page("<ScrollView id='view' style='defaultScrollAnchor(.bottom\(role))'><VStack id='rows'>\(rows)</VStack></ScrollView>")
        #expect(await waitUntil { page.window.placeFromEnd == 0 })
        page.update([
            scrollsToRow ? .scrollIntoView(nodeID: page.id("row-20"), anchor: .top, animated: false)
                : .scrollTo(nodeID: page.id("view"), x: 0, y: 100, animated: false),
        ], nil)
        #expect(await waitUntil { page.window.placeFromEnd.map { $0 < -100 } == true })
        let before = try #require(await settledDrawing(patience: .milliseconds(300)) { page.window.draw() })

        page.update([.insertSubtree(parentID: page.id("rows"), previousSiblingID: page.id("row-39"), node: Page.text("Row 40"))], nil)
        #expect(await waitUntil { page.node("rows")?.children.count == 41 })
        let after = try #require(await settledDrawing(expected: before, patience: .milliseconds(300)) { page.window.draw() })
        #expect(after.looksLike(before))
        await page.close()
    }

    @Test("Ten updates move at the same time, each in its own animation")
    func tenUpdates() async throws {
        let box = "fill(Color(red: 1, green: 0, blue: 0)).frame(width: 20, height: 10)"
        let boxes = (0..<10).map { #"<Rectangle id="\#($0)" style="\#(box).offset(x: -60)" />"# }.joined()
        let page = try await Page(#"<VStack spacing="10">\#(boxes)</VStack>"#)
        for index in 0..<10 {
            let op = RenderOp.setAttribute(nodeID: page.id("\(index)"), name: "style", value: "\(box).offset(x: 60)")
            page.update([op], ".linear(duration: \(20 + index))")
        }
        // Every box has left its place, and none has arrived.
        let areMoving = await waitUntil {
            guard let drawing = page.window.draw() else { return false }
            return (0..<10).allSatisfy { index in
                let part = drawing.part(ofRowAt: CGFloat(10 + 20 * index), red: 255, green: 0, blue: 0)
                return part.map { $0.lowerBound > 31 && $0.upperBound < 169 } ?? false
            }
        }
        #expect(areMoving)
        await page.close()
    }
}

/// SwiftUI has to build the view of an element again before it can scale or rotate it for the first time.
@MainActor
@Suite("The first scale or rotation of an element", .oneAtATime)
struct FirstEffectTests {
    private nonisolated static let red = "fill(Color(red: 1, green: 0, blue: 0)).frame(width: 100, height: 100)"
    private nonisolated static let square = "<Rectangle style='\(red)' />"
    /// One red pixel.
    private nonisolated static let picture = """
    data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==
    """

    /// Each element is a square in the middle of the page. If SwiftUI faded one view into another, it would not be red.
    @Test("It comes and goes in the animation of an update, and is there at once without one", arguments: [
        "<VStack id='it'>\(square)</VStack>",
        "<VStack id='it' style='padding(8).border(.clear)'>\(square)</VStack>",
        "<VStack id='it' style='transition(.move(edge: .leading))'>\(square)</VStack>",
        "<Group id='it'>\(square)</Group>",
        "<Rectangle id='it' style='\(red)' />",
        "<ScrollView><LazyVStack style='padding(50)'><HStack id='it'>\(square)</HStack></LazyVStack></ScrollView>",
        "<VStack id='it'><AsyncImage url='\(picture)' style='resizable().frame(width: 100, height: 100)' /></VStack>",
    ], [
        // How wide the square is with each.
        (style: "scaleEffect(0.5)", width: 50.0),
        (style: "rotationEffect(.degrees(45))", width: 141),
    ])
    func comesAndGoes(element: String, effect: (style: String, width: CGFloat)) async throws {
        let css = ".first { \(effect.style); }"
        let page = try await Page(element, css: css)
        page.setClass("first", animation: ".linear(duration: 100)")
        let start = try #require(await page.nextWidthOfSquare())
        #expect(abs(start - 100) < abs(start - effect.width))
        await page.close()

        let otherPage = try await Page(element, css: css)
        otherPage.setClass("first", animation: nil)
        let end = try #require(await otherPage.nextWidthOfSquare())
        #expect(abs(end - effect.width) <= 1)
        otherPage.setClass("", animation: ".linear(duration: 100)")
        let wayBack = try #require(await otherPage.nextWidthOfSquare())
        #expect(abs(wayBack - effect.width) < abs(wayBack - 100))
        await otherPage.close()
    }

    @Test("What else the update changes in the element moves, too")
    func otherChanges() async throws {
        let css = ".first { scaleEffect(0.5); } .first Rectangle { offset(x: 40); }"
        let page = try await Page("<VStack id='it'>\(Self.square)</VStack>", css: css)
        page.setClass("first", animation: ".linear(duration: 100)")
        _ = await page.nextWidthOfSquare()
        let part = try #require(page.partOfSquare)
        // At the end, the middle of the square is at 120.
        #expect((part.lowerBound + part.upperBound) / 2 < 110)
        await page.close()
    }

    @Test("Without a style sheet, it comes and goes with the style attribute", arguments: [
        (nil, "scaleEffect(0.5)"), ("scaleEffect(0.5)", nil),
    ] as [(String?, String?)])
    func styleAttribute(before: String?, after: String?) async throws {
        let page = try await Page("<VStack id='it' style='\(before ?? "")'>\(Self.square)</VStack>")
        let width = try #require(page.widthOfSquare)
        #expect(width == (before == nil ? 100 : 50))
        let op: RenderOp = after.map { .setAttribute(nodeID: page.id("it"), name: "style", value: $0) }
            ?? .removeAttribute(nodeID: page.id("it"), name: "style")
        page.update([op], ".linear(duration: 100)")
        let next = try #require(await page.nextWidthOfSquare())
        #expect(abs(next - width) < 25)
        await page.close()
    }

    @Test("An element that is on its way in does not come in again")
    func runningTransition() async throws {
        let page = try await Page("<ZStack id='outer'><Text>A</Text></ZStack>", css: ".first { scaleEffect(0.5); }")
        let square = FyreSubtreeNode(id: 101, kind: .element, tagName: "Rectangle", attributes: ["style": Self.red])
        let stack = FyreSubtreeNode(
            id: 100, kind: .element, tagName: "VStack",
            attributes: ["id": "it", "style": "transition(.move(edge: .leading))"], children: [square]
        )
        page.update([.insertSubtree(parentID: page.id("outer"), previousSiblingID: nil, node: stack)], ".linear(duration: 4)")
        #expect(await waitUntil { page.partOfSquare.map { $0.upperBound > 50 } ?? false })
        page.setClass("first", animation: ".linear(duration: 2)")
        // Its right edge never comes back, until the square has its new size.
        var isBack = false
        #expect(await waitUntil {
            isBack = isBack || (page.partOfSquare?.upperBound ?? 0) < 50
            return page.widthOfSquare == 50
        })
        #expect(!isBack)
        await page.close()
    }

    /// Notes each view that SwiftUI builds for an element. A new one gets another number.
    @MainActor
    private final class BuiltViews {
        var ids: Set<UUID> = []

        struct Item: View {
            let views: BuiltViews
            @State private var id = UUID()

            var body: some View {
                let _ = views.ids.insert(id)
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    @Test("SwiftUI does not build an element again that has an animation without an end, or is around one", arguments: [
        ("<VStack id='it' style='phaseAnimator(.pulse)'><Gauge /></VStack>", ["first"], 1),
        ("<VStack id='it' step='1' style='animation(.linear.repeatForever(), value: attr(step))'><Gauge /></VStack>", ["first"], 1),
        ("<VStack id='it'><HStack><Image systemName='star' style='bold().symbolEffect(.pulse)' /></HStack><Gauge /></VStack>", ["first"], 1),
        // The animation that comes with a class is new to SwiftUI. The scale after it is not.
        ("<VStack id='it'><Gauge /></VStack>", ["pulse", "pulse first"], 2),
        ("<VStack id='it' style='symbolEffect(.pulse, value: 1)'><Gauge /></VStack>", ["first"], 2),
        ("<VStack id='it'><Gauge /></VStack>", ["first"], 2),
    ])
    func endlessAnimation(element: String, classes: [String], builtViews: Int) async throws {
        let views = BuiltViews()
        let registry = FyreElementRegistry.standard()
        registry.registerView("Gauge") { _ in BuiltViews.Item(views: views) }
        let css = ".first { scaleEffect(0.5); } .pulse { phaseAnimator(.pulse); }"
        let page = try await Page(element, css: css, registry: registry, comesToRest: false)
        #expect(await waitUntil { views.ids.count == 1 })
        for name in classes {
            page.setClass(name, animation: ".linear(duration: 0.1)")
            let style = name == "pulse" ? "phaseAnimator(.pulse)" : "scaleEffect(0.5)"
            #expect(await waitUntil { page.node("it")?.styles?.first == style })
            for _ in 0..<20 { await Task.yield() }
            _ = page.window.draw()
        }
        #expect(views.ids.count == builtViews)
        await page.close()
    }
}

@MainActor
@Suite("An update of one element in a page", .oneAtATime)
struct SingleUpdateTests {
    @Test("The elements in a stack do not run again when its spacing changes")
    func spacing() async throws {
        var runs = 0
        let registry = FyreElementRegistry.standard()
        registry.registerView("Gauge") { _ in
            runs += 1
            return Color.red.frame(width: 10, height: 1)
        }
        let rows = String(repeating: "<Gauge />", count: 50)
        let page = try await Page("<VStack id='it' spacing='0'>\(rows)</VStack>", registry: registry)
        #expect(runs >= 50)
        runs = 0
        let before = page.window.draw()
        page.update([.setAttribute(nodeID: page.id("it"), name: "spacing", value: "2")], nil)
        #expect(await waitUntil { page.window.draw() != before })
        #expect(runs == 0)
        await page.close()
    }

    #if os(macOS)
    /// SwiftUI finds out in the background what is in a view, and compares the bytes of the old and the new one until then. On a
    /// busy device, it can take long until it knows. In this process it never does, because the job gets no thread.
    @Test("The elements also do not run again while SwiftUI compares them byte by byte")
    func spacingAtStart() async {
        await #expect(processExitsWith: .success) {
            let never = DispatchSemaphore(value: 0)
            for _ in 0..<200 { DispatchQueue.global(qos: .utility).async { never.wait() } }
            try await OneAtATimeTrait.inOwnProcess { try await SingleUpdateTests().spacing() }
        }
    }
    #endif
}

/// The rows of a page, written in SwiftUI.
@MainActor
@Observable
private final class Rows {
    var count = 40
}

private struct EndingRows: View {
    let model: Rows
    let isOnlyStart: Bool

    var body: some View {
        let rows = ScrollView { VStack { ForEach(0..<model.count, id: \.self) { Text(verbatim: "Row \($0)") } } }
        if isOnlyStart { rows.defaultScrollAnchor(.bottom, for: .initialOffset) } else { rows.defaultScrollAnchor(.bottom) }
    }
}

/// A page in a window. It finds its elements by their `id`.
@MainActor
private final class Page {
    private static let size = CGSize(width: 200, height: 200)

    let window: HostedWindow<FyreView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    init(
        _ body: String, css: String = "", registry: FyreElementRegistry = .standard(), comesToRest: Bool = true
    ) async throws {
        engine = FyreEngine(host: host, registry: registry)
        let style = css.isEmpty ? "" : "<style type=\"text/swiftui+vss\">\(css)</style>"
        host.registerRoute("/page", vml: "<vml><head>\(style)</head><body>\(body)</body></vml>")
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        self.session = session
        let window = HostedWindow(FyreView(session: session), size: Self.size, allowsFocus: false)
        self.window = window
        window.ignoreSafeArea()
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        if comesToRest { _ = await settledDrawing { window.draw() } }
    }

    static func text(_ text: String, id: FyreNodeID = 100) -> FyreSubtreeNode {
        FyreSubtreeNode(id: id, kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: id + 1, kind: .text, textValue: text),
        ])
    }

    func node(_ name: String) -> FyreNode? {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.explicitID == name { return node }
            nodes += node.children
        }
        return nil
    }

    func id(_ name: String) -> FyreNodeID { node(name)?.id ?? 0 }

    /// The view of the system for the first field.
    var field: AnyObject? {
        #if os(macOS)
        var views: [NSView] = [window.hosting]
        func isField(_ view: NSView) -> Bool { view is NSTextField }
        #else
        var views: [UIView] = [window.window]
        func isField(_ view: UIView) -> Bool { view is UITextField }
        #endif
        while let view = views.popLast() {
            if isField(view) { return view }
            views += view.subviews
        }
        return nil
    }

    func update(_ ops: [RenderOp], _ animation: String?) {
        host.emitOps(tabID: session.id, ops: ops, animation: animation)
    }

    /// Sets the class of the element "it".
    func setClass(_ name: String, animation: String?) {
        update([.setAttribute(nodeID: id("it"), name: "class", value: name)], animation)
    }

    /// Checks that the window looks the same as a new one with `expected`.
    func expectMatch(
        sourceLocation: SourceLocation = #_sourceLocation, @ViewBuilder expected: () -> some View
    ) async throws {
        let view = expected().frame(maxWidth: .infinity, maxHeight: .infinity)
        let other = HostedWindow(view, size: Self.size, allowsFocus: false)
        other.ignoreSafeArea()
        let drawing = await settledDrawing { other.hasAppeared ? other.draw() : nil }
        other.close()
        let expected = try #require(drawing, sourceLocation: sourceLocation)
        let actual = try #require(await settledDrawing(expected: expected) { self.window.draw() }, sourceLocation: sourceLocation)
        let difference = actual.difference(from: expected)
        #expect(actual.looksLike(expected), "The drawings differ by \(difference)", sourceLocation: sourceLocation)
    }

    /// Where the pure red is in the middle of the window.
    var partOfSquare: ClosedRange<CGFloat>? { window.draw()?.part(ofRowAt: 100, red: 255, green: 0, blue: 0) }
    var widthOfSquare: CGFloat? { partOfSquare.map { $0.upperBound - $0.lowerBound } }

    /// The first width along the middle row after the square starts moving, or `nil` if it never moves.
    /// Checking an upper row (`y = 60`) too detects small rotations right away, because `100 / cos(theta)`
    /// along the middle row stays flat for the first several degrees (#518).
    func nextWidthOfSquare() async -> CGFloat? {
        func measure() -> (width: CGFloat?, upper: ClosedRange<CGFloat>?) {
            guard let drawing = window.draw() else { return (nil, nil) }
            let middle = drawing.part(ofRowAt: 100, red: 255, green: 0, blue: 0)
            let upper = drawing.part(ofRowAt: 60, red: 255, green: 0, blue: 0)
            return (middle.map { $0.upperBound - $0.lowerBound }, upper)
        }
        let initial = measure()
        var found: CGFloat?
        let changed = await waitUntil(minimumChecks: 10, pollInterval: .milliseconds(50)) {
            let current = measure()
            guard let width = current.width, width != initial.width || current.upper != initial.upper else {
                return false
            }
            found = width
            return true
        }
        return changed ? found : nil
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
