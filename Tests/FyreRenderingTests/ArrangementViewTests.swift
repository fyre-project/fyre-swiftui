#if !os(watchOS) && canImport(SwiftUI, _version: 8.1)
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("ArrangementView", .oneAtATime)
struct ArrangementViewTests {
    /// A wide and a tall room, because an arrangement follows its shape.
    nonisolated private static let sizes = [CGSize(width: 400, height: 300), CGSize(width: 300, height: 400)]

    /// The first part leaves room around itself, so that a part under it shows.
    private static let parts = """
    <Color name="red" style="frame(maxWidth: 100, maxHeight: 80)" /><Color name="blue" template="secondary" />
    """

    /// A drawing in one color has nothing to compare, and SwiftUI makes such ones here: an iPhone shows only the first part of
    /// an arrangement, and a real Apple TV draws one color for a first part with only an ideal size. So a mark goes into a
    /// corner, as ``marked()`` does for a view.
    private static func markedPage(_ parts: String) -> String {
        """
        <ArrangementView style="overlay(alignment: .topLeading, content: :mark)">
            \(parts)
            <Color name="green" template="mark" style="frame(width: 10, height: 10)" />
        </ArrangementView>
        """
    }

    @available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *)
    private var arrangement: some View {
        ArrangementView { Color.red.frame(maxWidth: 100, maxHeight: 80) } secondary: { Color.blue }
    }

    @Test("The two parts are where SwiftUI has them", arguments: sizes)
    func parts(size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch("<ArrangementView>\(Self.parts)</ArrangementView>", size: size) { arrangement }
    }

    @Test("A style", arguments: ["split", "split.axes(.vertical)", "overlay", "overlay.axes(.horizontal)"], sizes)
    func style(name: String, size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch(
            "<ArrangementView style='arrangementViewStyle(.\(name))'>\(Self.parts)</ArrangementView>", size: size
        ) {
            switch name {
            case "split": arrangement.arrangementViewStyle(.split)
            case "split.axes(.vertical)": arrangement.arrangementViewStyle(.split.axes(.vertical))
            case "overlay": arrangement.arrangementViewStyle(.overlay)
            default: arrangement.arrangementViewStyle(.overlay.axes(.horizontal))
            }
        }
    }

    #if os(iOS)
    /// Only when it takes the whole screen of a folding iPhone does an arrangement see the hinge.
    @Test("An arrangement on the whole screen is where SwiftUI has it", arguments: ["automatic", "split", "overlay"])
    func wholeScreen(name: String) async throws {
        guard #available(iOS 27.1, *) else { return }
        try await expectMatch(
            "<ArrangementView style='arrangementViewStyle(.\(name))'>\(Self.parts)</ArrangementView>",
            size: UIScreen.main.bounds.size
        ) {
            switch name {
            case "split": arrangement.arrangementViewStyle(.split)
            case "overlay": arrangement.arrangementViewStyle(.overlay)
            default: arrangement.arrangementViewStyle(.automatic)
            }
        }
    }
    #endif

    @Test("The size of the first part", arguments: [
        "splitArrangementLayoutRatio(0.3)",
        "splitArrangementLayoutRatio(idealHorizontal: 0.3, idealVertical: 0.2)",
        "splitArrangementLayoutSize(idealWidth: 120, idealHeight: 90)",
        "splitArrangementFixedLayoutSize()",
    ], sizes)
    func sizeOfTheFirstPart(style: String, size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch(Self.markedPage("""
        <Color name="red" style="frame(idealWidth: 100, idealHeight: 80).\(style)" />
        <Color name="blue" template="secondary" />
        """), size: size) {
            ArrangementView {
                let part = Color.red.frame(idealWidth: 100, idealHeight: 80)
                switch style {
                case "splitArrangementLayoutRatio(0.3)": part.splitArrangementLayoutRatio(0.3)
                case "splitArrangementLayoutRatio(idealHorizontal: 0.3, idealVertical: 0.2)":
                    part.splitArrangementLayoutRatio(idealHorizontal: 0.3, idealVertical: 0.2)
                case "splitArrangementLayoutSize(idealWidth: 120, idealHeight: 90)":
                    part.splitArrangementLayoutSize(idealWidth: 120, idealHeight: 90)
                default: part.splitArrangementFixedLayoutSize()
                }
            } secondary: {
                Color.blue
            }
            .marked()
        }
    }

    @Test("The edge of the first part in an overlay", arguments: ["leading", "trailing", "top", "bottom"], sizes)
    func overlayEdge(edge: String, size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch("""
        <ArrangementView style="arrangementViewStyle(.overlay)">
            <Color name="red" style="frame(maxWidth: 100, maxHeight: 80).overlayArrangementEdge(.\(edge))" />
            <Color name="blue" template="secondary" />
        </ArrangementView>
        """, size: size) {
            ArrangementView {
                let part = Color.red.frame(maxWidth: 100, maxHeight: 80)
                switch edge {
                case "leading": part.overlayArrangementEdge(.leading)
                case "trailing": part.overlayArrangementEdge(.trailing)
                case "top": part.overlayArrangementEdge(.top)
                default: part.overlayArrangementEdge(.bottom)
                }
            } secondary: {
                Color.blue
            }
            .arrangementViewStyle(.overlay)
        }
    }

    @Test("Several views in a part", arguments: sizes)
    func severalViews(size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch("""
        <ArrangementView>
            <Text template="primary">A</Text>
            <Text template="primary">B</Text>
            <Text template="secondary">C</Text>
        </ArrangementView>
        """, size: size) {
            ArrangementView {
                Text("A")
                Text("B")
            } secondary: {
                Text("C")
            }
        }
    }

    @Test("A part without a view", arguments: sizes)
    func emptyPart(size: CGSize) async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        try await expectMatch(
            Self.markedPage("<Color name='red' style='frame(maxWidth: 100, maxHeight: 80)' />"), size: size
        ) {
            ArrangementView { Color.red.frame(maxWidth: 100, maxHeight: 80) } secondary: { }.marked()
        }
        try await expectMatch(
            Self.markedPage("<Color name='blue' template='secondary' style='frame(maxWidth: 100, maxHeight: 80)' />"), size: size
        ) {
            ArrangementView { } secondary: { Color.blue.frame(maxWidth: 100, maxHeight: 80) }.marked()
        }
    }

    /// SwiftUI draws the first part of an overlay above the second, although the second comes later in the page.
    @Test("A point where the parts of an overlay meet is on the first part")
    func overlayOrder() async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <ArrangementView style="arrangementViewStyle(.overlay)">
            <Color id="first" name="red" style="frame(width: 100, height: 80)" />
            <Color name="blue" template="secondary" />
        </ArrangementView>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        #expect(await waitUntil { session.hasRenderedBody })
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 300))
        defer { window.close() }

        var nodes = [session.store.root].compactMap(\.self)
        var first: FyreNode?
        while let node = nodes.popLast() {
            if node.explicitID == "first" { first = node }
            nodes += node.children
        }
        let id = try #require(first).id
        let box = try #require(await waitUntilStill { session.geometry.layoutBox(for: id) })
        #expect(session.geometry.hitTest(x: box.x + box.width / 2, y: box.y + box.height / 2) == id)
        await engine.shutdown()
    }

    /// Only a device that folds has a hinge, and only there does a view hear anything.
    @Test("A page hears of the hinge what a view hears")
    func hinge() async throws {
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *) else { return }
        var calls: [String] = []
        let heard = Heard()
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <Color name="red" style="onHingeChange(hinged).onHingeChange(isEnabled: false, muted)" />
        """)
        host.onInput { _, _, event in heard.add(event) }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        // Both are in one window, so that they hear of the hinge at the same time.
        let window = HostedWindow(
            HStack {
                Color.red.onHingeChange { calls.append("hinged \(Self.text($0)), \(Self.text($1))") }
                FyreView(session: session)
            },
            size: CGSize(width: 400, height: 300)
        )
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        let both = try #require(await waitUntilStill { [calls, heard.all] })
        #expect(both[1] == both[0])
        await engine.shutdown()
    }

    @available(iOS 27.1, macOS 27.1, tvOS 27.1, visionOS 27.1, *)
    private static func text(_ context: DeviceHingeContext) -> String {
        guard let hinge = context.hinge else { return "none" }
        let status = hinge.status == .closed ? "closed" : hinge.status == .fullyOpen ? "fullyOpen" : "partiallyOpen"
        return "\(status) \(Int(hinge.angle.degrees.rounded()))"
    }
}

extension View {
    /// A green mark in the top leading corner.
    fileprivate func marked() -> some View {
        overlay(alignment: .topLeading) { Color.green.frame(width: 10, height: 10) }
    }
}

/// The events that a page has sent, written as ``ArrangementViewTests`` writes what a view hears.
private final class Heard: Sendable {
    private let events = Mutex<[String]>([])

    var all: [String] { events.withLock { $0 } }

    func add(_ event: FyreInputEvent) {
        guard case .customEvent(_, let name, let detail?, _) = event,
              let contexts = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: [String: Any]]
        else { return }
        let texts = ["oldContext", "newContext"].map { key in
            guard let hinge = contexts[key]?["hinge"] as? [String: Any], let status = hinge["status"] as? String,
                  let angle = hinge["angle"] as? Double
            else { return "none" }
            return "\(status) \(Int(angle.rounded()))"
        }
        events.withLock { $0.append("\(name) \(texts.joined(separator: ", "))") }
    }
}
#endif
