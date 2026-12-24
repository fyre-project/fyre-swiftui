#if !os(watchOS)
import FyreBridge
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

/// A page in a window. It finds its elements by their `id`.
@MainActor
private final class Page {
    private static let size = CGSize(width: 200, height: 200)

    let window: HostedWindow<FyreView>
    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    init(_ vml: String) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let root = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        self.window = window
        window.hosting.safeAreaRegions = []
        #expect(await settledDrawing { window.hasAppeared ? window.draw() : nil } != nil)
    }

    static func text(_ text: String) -> FyreSubtreeNode {
        FyreSubtreeNode(id: 100, kind: .element, tagName: "Text", children: [
            FyreSubtreeNode(id: 101, kind: .text, textValue: text),
        ])
    }

    func id(_ name: String) -> FyreNodeID {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.explicitID == name { return node.id }
            nodes += node.children
        }
        return 0
    }

    func update(_ ops: [RenderOp], _ animation: String?) {
        host.emitOps(tabID: session.id, ops: ops, animation: animation)
    }

    /// Checks that the window looks the same as a new one with `expected`.
    func expectMatch(
        sourceLocation: SourceLocation = #_sourceLocation, @ViewBuilder expected: () -> some View
    ) async throws {
        let view = expected().frame(maxWidth: .infinity, maxHeight: .infinity)
        let other = HostedWindow(view, size: Self.size)
        other.hosting.safeAreaRegions = []
        let drawing = await settledDrawing { other.hasAppeared ? other.draw() : nil }
        other.close()
        let expected = try #require(drawing, sourceLocation: sourceLocation)
        let actual = try #require(await settledDrawing(expected: expected) { self.window.draw() }, sourceLocation: sourceLocation)
        let difference = actual.difference(from: expected)
        #expect(actual.looksLike(expected), "The drawings differ by \(difference)", sourceLocation: sourceLocation)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
