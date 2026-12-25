#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport

/// With Reduce Motion a page still changes, but goes straight from the old picture to the new one.
///
/// Every case also runs without the setting, where it has to move. Otherwise the test could not see motion.
@Suite("Reduce Motion", .oneAtATime)
@MainActor
struct ReduceMotionTests {
    private nonisolated static let box = "frame(width: 40, height: 40)"
    private static let bell = "font(.system(size: 60))"

    @Test("An animated change shows at once", arguments: [
        ("animation(.linear(duration: 1), value: step)", "animation(.linear(duration: 1), value: step)"),
        ("animation(.linear(duration: 1))", "animation(.linear(duration: 1))"),
        ("animation(.linear(duration: 1), value: 1)", "animation(.linear(duration: 1), value: 2)"),
    ])
    func animation(old: String, new: String) async throws {
        try await expectNoMotion(#"<Rectangle id="it" step="1" style="\#(Self.box).offset(x: 0).\#(old)" />"#) { element in
            [
                .setAttribute(nodeID: element.id, name: "step", value: "2"),
                .setAttribute(nodeID: element.id, name: "style", value: "\(Self.box).offset(x: 80).\(new)"),
            ]
        }
    }

    @Test("An element appears without moving in", arguments: [
        ".slide", ".move(edge: .bottom)", ".scale", ".offset(x: 60, y: 0)", ".push(from: .trailing)", ".blurReplace",
    ])
    func transition(_ transition: String) async throws {
        let stack = #"<ZStack id="it" step="1" style="animation(.linear(duration: 1), value: step)"><Text>Here</Text></ZStack>"#
        try await expectNoMotion(stack) { element in
            let style = "\(Self.box).transition(\(transition))"
            let box = FyreSubtreeNode(id: 100, kind: .element, tagName: "Rectangle", attributes: ["style": style])
            return [
                .setAttribute(nodeID: element.id, name: "step", value: "2"),
                .insertSubtree(parentID: element.id, previousSiblingID: nil, node: box),
            ]
        }
    }

    /// What an update can do to the children of an element.
    enum ChildChange: CaseIterable {
        case insertion, removal, move

        private static let blue = "\(box).foregroundStyle(.blue).offset(x: -60)"
        private static let guest = "\(box).transition(.offset(x: 80, y: 0))"

        /// In the ZStack nothing changes its place, so only the transition can move.
        ///
        /// The guest is beside the blue square, and not on it. SwiftUI puts a view that leaves behind all others, and in
        /// macOS 27.0 it fades out there, whatever its transition is.
        func page(style: String = "") -> String {
            let stack = self == .move ? "VStack" : "ZStack"
            return """
            <\(stack) id="it" style="\(style)">
                <Rectangle style="\(Self.blue)" />
                <VStack id="guest" style="\(Self.guest)"><Rectangle style="foregroundStyle(.red)" /></VStack>
            </\(stack)>
            """
        }

        @MainActor
        func ops(on stack: FyreNode) -> [RenderOp] {
            let children = stack.children.filter { $0.kind == .element }
            func insert(_ id: FyreNodeID, style: String) -> RenderOp {
                let node = FyreSubtreeNode(id: id, kind: .element, tagName: "Rectangle", attributes: ["style": style])
                return .insertSubtree(parentID: stack.id, previousSiblingID: children[1].id, node: node)
            }
            return switch self {
            case .insertion: [insert(100, style: Self.guest)]
            case .removal: [.removeNode(nodeID: children[1].id)]
            case .move: [.removeNode(nodeID: children[0].id), insert(children[0].id, style: Self.blue)]
            }
        }
    }

    @Test("An element comes, goes or moves in the animation of the update", arguments: ChildChange.allCases)
    func childrenInAnimatedUpdate(change: ChildChange) async throws {
        try await expectNoMotion(change.page(), animation: ".linear(duration: 1)", change: change.ops)
    }

    @Test("animation() on an element also covers its children", arguments: ChildChange.allCases)
    func childrenOfAnimatedElement(change: ChildChange) async throws {
        try await expectNoMotion(change.page(style: "animation(.linear(duration: 1))"), change: change.ops)
    }

    /// A new class changes nothing yet. The style that follows from it comes in an update of its own.
    @Test("A style changes in the animation of the update", arguments: [
        ("style", "\(box).offset(x: 0)", "\(box).offset(x: 80)"),
        ("class", "left", "right"),
    ])
    func styleInAnimatedUpdate(attribute: String, old: String, new: String) async throws {
        let page = """
        <vml>
            <head><style type="text/swiftui+vss">
                .left { \(Self.box); offset(x: 0); }
                .right { \(Self.box); offset(x: 80); }
            </style></head>
            <body><Rectangle id="it" \(attribute)="\(old)" /></body>
        </vml>
        """
        try await expectNoMotion(page, animation: ".linear(duration: 1)") { element in
            [.setAttribute(nodeID: element.id, name: attribute, value: new)]
        }
    }

    /// The rule comes before what the element says itself. So nothing tells the view beforehand where the scale will be.
    @Test("An element grows and turns under the pointer", arguments: [
        #"<VStack id="it" style="\#(moving)"><Text>A</Text></VStack>"#,
        #"<VStack id="it" style="padding(8).background(.yellow).\#(moving).padding(4)"><Text>A</Text></VStack>"#,
        #"<VStack id="it" style="\#(moving)"><TextField value="A" style="frame(width: 40)" /></VStack>"#,
        #"<Text id="it" style="bold().padding(8).background(.yellow).\#(moving)">A</Text>"#,
        #"<Image id="it" systemName="star.fill" style="resizable().\#(box).\#(moving)" />"#,
        #"<Rectangle id="it" style="\#(box).\#(moving)" />"#,
        #"<Circle id="it" style="\#(moving).\#(box)" />"#,
    ], ["scaleEffect(0.5)", "rotationEffect(.degrees(20), anchor: .leading)"])
    func effectUnderPointer(element: String, effect: String) async throws {
        let page = """
        <vml>
            <head><style type="text/swiftui+vss">#it:hover { \(effect); }</style></head>
            <body>\(element)</body>
        </vml>
        """
        try await expectNoMotion(page) { [.setInteractionStates(nodeID: $0.id, states: .hover)] }
    }

    private nonisolated static let moving = "animation(.linear(duration: 1))"

    @Test("A symbol is replaced at once")
    func contentTransition() async throws {
        let heart = #"<Image id="it" systemName="heart" style="\#(Self.bell).contentTransition(.symbolEffect)" />"#
        try await expectNoMotion(heart) { element in
            [.setAttribute(nodeID: element.id, name: "systemName", value: "star.fill")]
        }
    }

    @Test("A symbol gets its new size at once", arguments: ["", #"on="false""#, #"on="0""#, #"on="maybe""#])
    func scaleEffect(attribute: String) async throws {
        // Before macOS 26, no picture shows this effect.
        guard #available(macOS 26, *) else { return }
        let style = "\(Self.bell).symbolEffect(.scale.up, isActive: attr(on))"
        try await expectNoMotion(#"<Image id="it" systemName="bell.fill" \#(attribute) style="\#(style)" />"#) { element in
            [.setAttribute(nodeID: element.id, name: "on", value: "true")]
        }
    }

    /// The symbol also turns red, which shows when the change has arrived.
    @Test("A symbol stays still", arguments: [
        ".bounce", ".bounce.up.byLayer", ".breathe", ".rotate", ".wiggle",
    ], ["isActive: attr(on)", "value: on"])
    func movingEffect(effect: String, trigger: String) async throws {
        let style = "\(Self.bell).symbolEffect(\(effect), \(trigger))"
        try await expectNoMotion(#"<Image id="it" systemName="bell.fill" on="false" style="foregroundStyle(.black).\#(style)" />"#) { element in
            [
                .setAttribute(nodeID: element.id, name: "on", value: "true"),
                .setAttribute(nodeID: element.id, name: "style", value: "foregroundStyle(.red).\(style)"),
            ]
        }
    }

    @Test("A symbol that only dims goes on doing so", arguments: [".pulse", ".variableColor"])
    func dimmingEffect(effect: String) async throws {
        let style = "\(Self.bell).symbolEffect(\(effect), isActive: attr(on))"
        let page = #"<Image id="it" systemName="wifi" style="\#(style)" />"#
        #expect(try await moves(page, reduceMotion: true) { element in
            [.setAttribute(nodeID: element.id, name: "on", value: "true")]
        })
    }

    @Test("An attribute that gets the value of its fallback starts nothing", arguments: [
        "symbolEffect(.bounce, value: attr(step, 1))",
        "phaseAnimator(.heartbeat, trigger: attr(step, 1))",
        "phaseAnimator(phases: [phase(), phase(offsetY: 40)], trigger: attr(step, 1))",
        "keyframeAnimator(.shakeError, trigger: attr(step, 1))",
        "keyframeAnimator(keyframes: [keyframe(offsetY: 40), keyframe(offsetY: 0)], trigger: attr(step, 1))",
    ])
    func fallback(animator: String) async throws {
        let style = "\(Self.bell).\(animator)"
        let page = #"<Image id="it" systemName="bell.fill" style="foregroundStyle(.black).\#(style)" />"#
        func ops(step: String, on element: FyreNode) -> [RenderOp] {
            [
                .setAttribute(nodeID: element.id, name: "step", value: step),
                .setAttribute(nodeID: element.id, name: "style", value: "foregroundStyle(.red).\(style)"),
            ]
        }
        #expect(try await pictures(of: page, reduceMotion: false) { ops(step: "1", on: $0) } == 2)
        #expect(try await moves(page, reduceMotion: false) { ops(step: "2", on: $0) })
    }

    @Test("A script scrolls without an animation")
    func scrolling() async throws {
        let rows = (0..<50).map { #"<Text style="frame(height: 20)">Row \#($0)</Text>"# }.joined()
        try await expectNoMotion(#"<ScrollView id="it">\#(rows)</ScrollView>"#) { element in
            [.scrollTo(nodeID: element.id, x: 0, y: 500, animated: true)]
        }
        try await expectNoMotion(#"<ScrollView>\#(rows)<Text id="it">End</Text></ScrollView>"#) { element in
            [.scrollIntoView(nodeID: element.id, animated: true)]
        }
    }

    private func expectNoMotion(
        _ page: String,
        animation: String? = nil,
        sourceLocation: SourceLocation = #_sourceLocation,
        change: (FyreNode) -> [RenderOp]
    ) async throws {
        let still = try await pictures(of: page, animation: animation, reduceMotion: true, change: change)
        #expect(still == 2, "It moves with Reduce Motion", sourceLocation: sourceLocation)
        let moves = try await moves(page, animation: animation, reduceMotion: false, change: change)
        #expect(moves, "It does not move without Reduce Motion", sourceLocation: sourceLocation)
    }

    /// Whether a page moves after `change`. On a busy Mac, a whole animation can pass between two drawings, so it gets
    /// several tries.
    private func moves(
        _ page: String,
        animation: String? = nil,
        reduceMotion: Bool,
        change: (FyreNode) -> [RenderOp]
    ) async throws -> Bool {
        for _ in 0..<5 {
            if try await pictures(of: page, animation: animation, reduceMotion: reduceMotion, change: change) > 2 {
                return true
            }
        }
        return false
    }

    /// How many different pictures a page shows, from the last one before `change` until it stays still.
    ///
    /// `change` gets the element with the id "it". Three pictures already mean motion, so it counts no further.
    private func pictures(
        of page: String,
        animation: String? = nil,
        reduceMotion: Bool,
        change: (FyreNode) -> [RenderOp]
    ) async throws -> Int {
        let host = LocalVMLMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.loadVML(page, into: session.id)
        let window = HostedWindow(
            FyreView(session: session)
                .scrollIndicators(.never)
                .environment(\._accessibilityReduceMotion, reduceMotion),
            size: CGSize(width: 200, height: 200)
        )
        defer { window.close() }
        var last = await settledDrawing { window.hasAppeared && session.hasRenderedBody ? window.draw() : nil }

        let element = (1..<1_000).lazy.compactMap { session.store.node(for: $0) }.first { $0.attributes["id"] == "it" }
        host.emitOps(tabID: session.id, ops: change(try #require(element)), animation: animation)
        var count = 1
        _ = await waitUntilStill {
            let picture = window.draw()
            if picture != last {
                last = picture
                count += 1
            }
            return count > 1 ? min(count, 3) : nil
        }
        await engine.shutdown()
        return count
    }
}
#endif
