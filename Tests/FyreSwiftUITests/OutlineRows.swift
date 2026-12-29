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

    /// The text, or the address, that a drag of a row puts on the pasteboard.
    func dragged(row: Int, as type: NSPasteboard.PasteboardType = .string) -> String? {
        guard let outline = self as? NSOutlineView, let item = outline.item(atRow: row),
              let writer = outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: item) else { return nil }
        let pasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([writer])
        return pasteboard.string(forType: type)
    }

    /// The picture under the pointer while the user drags a row. `nil` if the row cannot be dragged, or if AppKit shows the row itself, which it draws
    /// before it asks SwiftUI for something else. No drag starts.
    func pictureOfDrag(row: Int) -> Drawing? {
        guard let outline = self as? NSOutlineView, let item = outline.item(atRow: row), let source = outline.dataSource,
              let writer = source.outlineView?(outline, pasteboardWriterForItem: item), let session = PictureSession.shared else { return nil }
        let itself = NSImage(size: rect(ofRow: row).size), pasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([writer])
        let dragged = NSDraggingItem(pasteboardWriter: writer)
        dragged.setDraggingFrame(rect(ofRow: row), contents: itself)
        (session.item, session.pasteboard) = (dragged, pasteboard)
        defer { (session.item, session.pasteboard) = (nil, nil) }
        let point = window?.convertPoint(toScreen: middle(ofRow: row)) ?? middle(ofRow: row)
        source.outlineView?(outline, draggingSession: session, willBeginAt: point, forItems: [item])
        defer { source.outlineView?(outline, draggingSession: session, endedAt: .zero, operation: []) }
        guard let picture = dragged.imageComponents?.first?.contents as? NSImage, picture !== itself else { return nil }
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { Drawing($0, scale: window?.backingScaleFactor ?? 2) }
    }

    /// Drops something on a row, and says whether the view takes it. The caller releases the pasteboard of the drag
    /// later, because SwiftUI loads what is on it after the drop.
    func drop(_ items: [any NSPasteboardWriting], onRow row: Int) -> (Drag?, Bool) {
        guard let outline = self as? NSOutlineView, let window, let source = outline.dataSource,
              let item = outline.item(atRow: row) else { return (nil, false) }
        let drag = Drag(of: items, in: window)
        let child = NSOutlineViewDropOnItemIndex
        let operation = source.outlineView?(outline, validateDrop: drag, proposedItem: item, proposedChildIndex: child)
        if let operation, !operation.isEmpty {
            return (drag, source.outlineView?(outline, acceptDrop: drag, item: item, childIndex: child) == true)
        }
        if #available(macOS 27, *) { return (drag, false) }
        // On macOS 26, a view in the row of a sidebar takes the drop, and not the list.
        guard let view = dropDestination(inRow: row) else { return (drag, false) }
        defer { if view.responds(to: #selector(NSView.draggingEnded(_:))) { view.draggingEnded(drag) } }
        guard !view.draggingEntered(drag).isEmpty else { return (drag, false) }
        return (drag, view.prepareForDragOperation(drag) && view.performDragOperation(drag))
    }

    /// The view on a row that wants drops, other than the list itself.
    private func dropDestination(inRow row: Int) -> NSView? {
        let middle = middle(ofRow: row)
        var views = [window?.contentView?.superview].compactMap(\.self)
        while let view = views.popLast() {
            if view !== self, !view.registeredDraggedTypes.isEmpty, view.convert(view.bounds, to: nil).contains(middle) { return view }
            views += view.subviews
        }
        return nil
    }

    /// A session that no system has started. SwiftUI only asks to be told of one before it lets a row move.
    private static let session = class_createInstance(NSDraggingSession.self, 0) as? NSDraggingSession

    /// Moves a row before the one above it in the same section, as the user does with the pointer, and says whether the
    /// view takes that. Nothing is dragged on the screen. The caller releases the pasteboard of the drag later.
    func dragUp(row: Int) -> (Drag?, Bool) {
        guard let outline = self as? NSOutlineView, let window, let source = outline.dataSource,
              let item = outline.item(atRow: row),
              let writer = source.outlineView?(outline, pasteboardWriterForItem: item) else { return (nil, false) }
        let drag = Drag(of: [writer], in: window)
        drag.draggingSource = outline
        let parent = outline.parent(forItem: item), child = outline.childIndex(forItem: item) - 1
        guard let session = Self.session else { return (drag, false) }
        source.outlineView?(outline, draggingSession: session, willBeginAt: middle(ofRow: row), forItems: [item])
        let operation = source.outlineView?(outline, validateDrop: drag, proposedItem: parent, proposedChildIndex: child)
        guard let operation, !operation.isEmpty else { return (drag, false) }
        return (drag, source.outlineView?(outline, acceptDrop: drag, item: parent, childIndex: child) == true)
    }
}

/// A session with one item that no system has started. AppKit has no way to make one, so it is never thrown away.
private final class PictureSession: NSDraggingSession {
    @MainActor static let shared = class_createInstance(PictureSession.self, 0) as? PictureSession

    var item: NSDraggingItem?
    var pasteboard: NSPasteboard?

    override var draggingPasteboard: NSPasteboard { pasteboard ?? NSPasteboard(name: .init("fyre-test")) }
    override var draggingFormation: NSDraggingFormation { get { .default } set {} }

    override func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stop = ObjCBool(false)
        if let item { block(item, 0, &stop) }
    }
}

extension NSWindow {
    /// The first outline view, such as a sidebar, which does not have to be inside the content view.
    var outlineView: NSOutlineView? {
        var views = [contentView?.superview].compactMap(\.self)
        while let view = views.popLast() {
            if let view = view as? NSOutlineView { return view }
            views += view.subviews
        }
        return nil
    }
}
#endif
