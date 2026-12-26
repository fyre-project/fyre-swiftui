#if os(macOS)
import AppKit
import FyreTestSupport

/// What the user of a Mac does with the rows that SwiftUI shows in an outline view, such as those of a table or of a
/// sidebar.
extension NSTableView {
    /// The middle of a row, in the coordinates of its window.
    func middle(ofRow row: Int) -> NSPoint {
        let rect = rect(ofRow: row)
        return convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    /// The menu of a secondary click on a row.
    func menu(ofRow row: Int) -> NSMenu? {
        guard let window, let click = NSEvent.mouseEvent(
            with: .rightMouseDown, location: middle(ofRow: row), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return nil }
        let menu = menu(for: click)
        if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
        return menu
    }

    /// The text that a drag of a row puts on the pasteboard.
    func dragged(row: Int) -> String? {
        guard let outline = self as? NSOutlineView, let item = outline.item(atRow: row),
              let writer = outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: item) else { return nil }
        let pasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([writer])
        return pasteboard.string(forType: .string)
    }

    /// Drops something on a row, and says whether the view takes it. The caller releases the pasteboard of the drag
    /// later, because SwiftUI loads what is on it after the drop.
    func drop(_ items: [any NSPasteboardWriting], onRow row: Int) -> (Drag?, Bool) {
        guard let outline = self as? NSOutlineView, let window, let source = outline.dataSource,
              let item = outline.item(atRow: row) else { return (nil, false) }
        let drag = Drag(of: items, in: window)
        let child = NSOutlineViewDropOnItemIndex
        let operation = source.outlineView?(outline, validateDrop: drag, proposedItem: item, proposedChildIndex: child)
        guard let operation, !operation.isEmpty else { return (drag, false) }
        return (drag, source.outlineView?(outline, acceptDrop: drag, item: item, childIndex: child) == true)
    }
}
#endif
