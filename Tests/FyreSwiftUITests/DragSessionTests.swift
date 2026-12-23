#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI
import FyreTestSupport

/// Drags a string from a pasteboard of its own onto the page, as AppKit would. The mouse stays where it is.
@MainActor
@Suite("Drag sessions", .oneAtATime)
struct DragSessionTests {
    @Test("The page hears how a drop goes on")
    func dropSession() async throws {
        guard #available(macOS 26, *) else { return }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: try LocalVMLParser.parse("""
        <Text style="frame(width: 300, height: 200).contentShape(.rect).dropDestination(action: dropped).dropConfiguration(operation: .move).onDropSessionUpdated(sessionChanged)">Here</Text>
        """, startingNodeID: &nextID))])
        _ = await waitUntil { session.store.root != nil }
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))

        var events: [(name: String, detail: String)] {
            host.recordedInputs.compactMap {
                guard case .customEvent(_, let name, let detail, _) = $0.event else { return nil }
                return (name, detail ?? "")
            }
        }
        let drag = Drag(of: "card", in: page.window)
        defer { drag.draggingPasteboard.releaseGlobally() }
        var operation: NSDragOperation = []
        let isAccepted = await waitUntil {
            guard let destination = destination(in: page.hosting) else { return false }
            operation = destination.draggingEntered(drag)
            return !operation.isEmpty
        }
        #expect(isAccepted)
        let destination = try #require(destination(in: page.hosting))
        operation = destination.draggingUpdated(drag)
        #expect(operation == .move)
        #expect(destination.performDragOperation(drag))
        destination.draggingEnded(drag)

        let hasArrived = await waitUntil {
            events.contains { $0.name == "sessionChanged" && $0.detail.contains(#""phase":"ended""#) }
                && events.contains { $0.name == "dropped" }
        }
        #expect(hasArrived, "\(events)")
        let changes = events.filter { $0.name == "sessionChanged" }.map(\.detail)
        #expect(changes.first?.contains(#""phase":"entering""#) == true, "\(changes)")
        #expect(changes.first?.contains(#""count":1"#) == true, "\(changes)")
        // One event for each new phase, not one for each movement.
        #expect(changes.count == Set(changes).count && changes.count <= 4, "\(changes)")

        page.close()
        await engine.shutdown()
    }

    /// The view that SwiftUI gets drops in.
    private func destination(in view: NSView) -> NSView? {
        var views = [view]
        while let view = views.popLast() {
            if !view.registeredDraggedTypes.isEmpty { return view }
            views += view.subviews
        }
        return nil
    }
}

@MainActor
private final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation = [.move, .copy, .generic]
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    init(of text: String, in window: NSWindow) {
        draggingDestinationWindow = window
        let size = window.contentLayoutRect.size
        draggingLocation = NSPoint(x: size.width / 2, y: size.height / 2)
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([text as NSString])
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions,
        for view: NSView?,
        classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
#endif
