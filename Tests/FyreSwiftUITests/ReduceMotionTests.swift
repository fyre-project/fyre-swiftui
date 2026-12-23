#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI
import FyreTestSupport

/// With Reduce Motion a page still changes, but goes straight from the old picture to the new one.
///
/// Every case also runs without the setting, where it has to move. Otherwise the test could not see motion.
@Suite("Reduce Motion", .oneAtATime)
@MainActor
struct ReduceMotionTests {
    private static let box = "frame(width: 40, height: 40)"
    private static let bell = "font(.system(size: 60))"

    @Test("An animated change shows at once", arguments: [
        ("animation(.linear(duration: 1), value: step)", "animation(.linear(duration: 1), value: step)"),
        ("animation(.linear(duration: 1))", "animation(.linear(duration: 1))"),
        ("animation(.linear(duration: 1), value: 1)", "animation(.linear(duration: 1), value: 2)"),
    ])
    func animation(old: String, new: String) async throws {
        try await expectNoMotion(#"<Rectangle id="it" step="1" style="\#(Self.box).offset(x: 0).\#(old)" />"#) { id in
            [
                .setAttribute(nodeID: id, name: "step", value: "2"),
                .setAttribute(nodeID: id, name: "style", value: "\(Self.box).offset(x: 80).\(new)"),
            ]
        }
    }

    @Test("An element appears without moving in", arguments: [
        ".slide", ".move(edge: .bottom)", ".scale", ".offset(x: 60, y: 0)", ".push(from: .trailing)", ".blurReplace",
    ])
    func transition(_ transition: String) async throws {
        let stack = #"<ZStack id="it" step="1" style="animation(.linear(duration: 1), value: step)"><Text>Here</Text></ZStack>"#
        try await expectNoMotion(stack) { id in
            let style = "\(Self.box).transition(\(transition))"
            let box = FyreSubtreeNode(id: 100, kind: .element, tagName: "Rectangle", attributes: ["style": style])
            return [
                .setAttribute(nodeID: id, name: "step", value: "2"),
                .insertSubtree(parentID: id, previousSiblingID: nil, node: box),
            ]
        }
    }

    @Test("A symbol is replaced at once")
    func contentTransition() async throws {
        let heart = #"<Image id="it" systemName="heart" style="\#(Self.bell).contentTransition(.symbolEffect)" />"#
        try await expectNoMotion(heart) { id in
            [.setAttribute(nodeID: id, name: "systemName", value: "star.fill")]
        }
    }

    @Test("A symbol gets its new size at once", arguments: ["", #"on="false""#, #"on="0""#, #"on="maybe""#])
    func scaleEffect(attribute: String) async throws {
        let style = "\(Self.bell).symbolEffect(.scale.up, isActive: attr(on))"
        try await expectNoMotion(#"<Image id="it" systemName="bell.fill" \#(attribute) style="\#(style)" />"#) { id in
            [.setAttribute(nodeID: id, name: "on", value: "true")]
        }
    }

    /// The symbol also turns red, which shows when the change has arrived.
    @Test("A symbol stays still", arguments: [
        ".bounce", ".bounce.up.byLayer", ".breathe", ".rotate", ".wiggle",
    ], ["isActive: attr(on)", "value: on"])
    func movingEffect(effect: String, trigger: String) async throws {
        let style = "\(Self.bell).symbolEffect(\(effect), \(trigger))"
        try await expectNoMotion(#"<Image id="it" systemName="bell.fill" on="false" style="foregroundStyle(.black).\#(style)" />"#) { id in
            [
                .setAttribute(nodeID: id, name: "on", value: "true"),
                .setAttribute(nodeID: id, name: "style", value: "foregroundStyle(.red).\(style)"),
            ]
        }
    }

    @Test("A symbol that only dims goes on doing so", arguments: [".pulse", ".variableColor"])
    func dimmingEffect(effect: String) async throws {
        let style = "\(Self.bell).symbolEffect(\(effect), isActive: attr(on))"
        let pictures = try await pictures(
            of: #"<Image id="it" systemName="wifi" style="\#(style)" />"#,
            reduceMotion: true
        ) { id in
            [.setAttribute(nodeID: id, name: "on", value: "true")]
        }
        #expect(pictures > 2)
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
        for (step, moves) in [("1", false), ("2", true)] {
            let pictures = try await pictures(
                of: #"<Image id="it" systemName="bell.fill" style="foregroundStyle(.black).\#(style)" />"#,
                reduceMotion: false
            ) { id in
                [
                    .setAttribute(nodeID: id, name: "step", value: step),
                    .setAttribute(nodeID: id, name: "style", value: "foregroundStyle(.red).\(style)"),
                ]
            }
            #expect((pictures > 2) == moves, "\(step)")
        }
    }

    @Test("A script scrolls without an animation")
    func scrolling() async throws {
        let rows = (0..<50).map { #"<Text style="frame(height: 20)">Row \#($0)</Text>"# }.joined()
        try await expectNoMotion(#"<ScrollView id="it">\#(rows)</ScrollView>"#) { id in
            [.scrollTo(nodeID: id, x: 0, y: 500, animated: true)]
        }
        try await expectNoMotion(#"<ScrollView>\#(rows)<Text id="it">End</Text></ScrollView>"#) { id in
            [.scrollIntoView(nodeID: id, animated: true)]
        }
    }

    private func expectNoMotion(
        _ page: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        change: (FyreNodeID) -> [RenderOp]
    ) async throws {
        let still = try await pictures(of: page, reduceMotion: true, change: change)
        #expect(still == 2, "It moves with Reduce Motion", sourceLocation: sourceLocation)
        let moving = try await pictures(of: page, reduceMotion: false, change: change)
        #expect(moving > 2, "It does not move without Reduce Motion", sourceLocation: sourceLocation)
    }

    /// How many different pictures a page shows, from the last one before `change` until it stays still.
    ///
    /// `change` gets the element with the id "it". Three pictures already mean motion, so it counts no further.
    private func pictures(
        of page: String,
        reduceMotion: Bool,
        change: (FyreNodeID) -> [RenderOp]
    ) async throws -> Int {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse(page, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        let window = HostedWindow(
            FyreView(session: session)
                .scrollIndicators(.never)
                .environment(\._accessibilityReduceMotion, reduceMotion),
            size: CGSize(width: 200, height: 200)
        )
        defer { window.close() }
        var last = await settledDrawing { window.hasAppeared && session.hasRenderedBody ? window.draw() : nil }

        let element = (1..<nextID).first { session.store.node(for: $0)?.attributes["id"] == "it" }
        host.emitOps(tabID: session.id, ops: change(try #require(element)))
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
