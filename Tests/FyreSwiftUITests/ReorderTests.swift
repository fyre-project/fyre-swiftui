import Foundation
#if os(macOS)
import AppKit
#endif
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// A drop cannot be driven without the mouse. So these check what the event says, and that a page offers the same
/// drag as SwiftUI does.
@MainActor
@Suite("Reordering", .oneAtATime)
struct ReorderTests {
    #if !os(tvOS)
    @Test("The event names the moved items and the place")
    func detail() throws {
        guard #available(iOS 27, macOS 27, watchOS 27, visionOS 27, *) else { return }
        let first = FyreRenderID.element(tagName: "Text", explicitID: "a")
        let second = FyreRenderID.node(7)

        #expect(json(ReorderContainerModifier.detail(moving: [first, second], before: nil, collectionID: ""))
            == #"{"ids":["a","7"]}"#)
        #expect(json(ReorderContainerModifier.detail(moving: [second], before: first, collectionID: "done"))
            == #"{"before":"a","collection":"done","ids":["7"]}"#)
    }

    private func json(_ detail: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: detail, options: .sortedKeys)
        return String(decoding: data ?? Data(), as: UTF8.self)
    }
    #endif

    #if os(macOS)
    /// The type of a row decides what a drag offers on macOS 27.0, and an id or a selection must not change that type.
    @Test("People can drag the rows of a page as in SwiftUI", arguments: [
        #"<Text id="a">A</Text><Text id="b">B</Text>"#, "<Text>A</Text><Text>B</Text>", "<Red /><Text>B</Text>",
    ], ["", #"selectionMode="single""#])
    func dragging(rows: String, selection: String) async throws {
        guard #available(macOS 27, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <List \(selection) style="reorderable().reorderContainer(move: moved)">\(rows)</List>
        """)
        let registry = FyreElementRegistry.standard()
        registry.registerView("Red") { _ in SwiftUI.Text("A").listRowBackground(SwiftUI.Color.red) }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        let expected = HostedWindow(ReorderableList(), size: CGSize(width: 320, height: 240))

        let isSame = await waitUntil {
            let types = dragTypes(of: expected.hosting)
            return !types.isEmpty && dragTypes(of: page.hosting) == types
        }
        #expect(isSame, "\(dragTypes(of: page.hosting)) and \(dragTypes(of: expected.hosting))")

        page.close()
        expected.close()
        await engine.shutdown()
    }

    /// What a drag of the first row of the list in `view` would carry.
    private func dragTypes(of view: NSView) -> [String] {
        var views = [view]
        while let view = views.popLast() {
            if let outline = view as? NSOutlineView, let item = outline.item(atRow: 0),
               let writer = outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: item)
            {
                return writer.writableTypes(for: NSPasteboard(name: .init("fyre-test"))).map(\.rawValue)
            }
            views += view.subviews
        }
        return []
    }
    #endif
}

#if os(macOS)
private struct ReorderableList: View {
    var body: some View {
        if #available(macOS 27, *) {
            SwiftUI.List {
                SwiftUI.ForEach(["a", "b"], id: \.self) { SwiftUI.Text($0.uppercased()) }.reorderable()
            }
            .reorderContainer(for: String.self, itemID: \.self) { _ in }
        }
    }
}
#endif
