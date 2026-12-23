#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Drags something from a pasteboard of its own onto the middle of a window, as AppKit would. The mouse stays where
/// it is.
@MainActor
public final class Drag: NSObject, @MainActor NSDraggingInfo {
    public let draggingPasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
    public let draggingDestinationWindow: NSWindow?
    public let draggingLocation: NSPoint
    public let draggingSourceOperationMask: NSDragOperation = [.move, .copy, .generic]
    public let draggedImageLocation = NSPoint.zero
    public let draggedImage: NSImage? = nil
    public let draggingSource: Any? = nil
    public let draggingSequenceNumber = 1
    public var draggingFormation = NSDraggingFormation.default
    public var animatesToDestination = false
    public var numberOfValidItemsForDrop = 1
    public let springLoadingHighlight = NSSpringLoadingHighlight.none

    public init(of items: [any NSPasteboardWriting], in window: NSWindow) {
        draggingDestinationWindow = window
        let size = window.contentLayoutRect.size
        draggingLocation = NSPoint(x: size.width / 2, y: size.height / 2)
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(items)
    }

    public func slideDraggedImage(to screenPoint: NSPoint) {}
    public func resetSpringLoading() {}
    public func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions,
        for view: NSView?,
        classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}

extension HostedWindow {
    /// The view that SwiftUI gets drops in.
    public var dropDestination: NSView? {
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if !view.registeredDraggedTypes.isEmpty { return view }
            views += view.subviews
        }
        return nil
    }
}

extension NSPasteboardItem {
    /// One thing that another app offers in several types, such as a picture and its address.
    public convenience init(_ contents: KeyValuePairs<UTType, Data>) {
        self.init()
        for (type, data) in contents { setData(data, forType: .init(type.identifier)) }
    }
}
#endif
