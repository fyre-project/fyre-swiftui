#if os(macOS)
import AppKit
import ObjectiveC
import Synchronization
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
    public var draggingSource: Any?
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

/// Files that another app only writes after the drop, as Photos and Mail do. AppKit lets nobody ask for them without a real drag.
/// So until the test closes this, all promised files come from here. Each has a type of its own.
///
/// Needs the ``Testing/Trait/oneAtATime`` trait.
public final class FilePromises: NSObject, NSFilePromiseProviderDelegate {
    private typealias Reader = @convention(block) (NSURL, NSError?) -> Void
    // SwiftUI calls these on any thread.
    private typealias Receive = @convention(block) @Sendable (
        NSFilePromiseReceiver, NSURL, NSDictionary, OperationQueue, @escaping Reader
    ) -> Void
    private typealias FileNames = @convention(block) @Sendable (NSFilePromiseReceiver) -> NSArray

    /// Somebody who waits for a file.
    private struct Receiver: @unchecked Sendable {
        let folder: URL
        let queue: OperationQueue
        let read: Reader
    }

    private final class Receivers: Sendable {
        let byType = Mutex<[String: Receiver]>([:])
    }

    private let names: [String]
    private let receivers = Receivers()
    private var originals: [(method: Method, implementation: IMP)] = []

    @MainActor
    public init(_ names: [String]) {
        OneAtATimeTrait.requireTurn()
        self.names = names
        super.init()
        let receive: Receive = { [receivers] receiver, folder, _, queue, read in
            let type = receiver.fileTypes.first ?? ""
            receivers.byType.withLock { $0[type] = Receiver(folder: folder as URL, queue: queue, read: read) }
        }
        // SwiftUI asks for the name when the file is there.
        let fileNames: FileNames = { receiver in names.filter { Self.type(of: $0) == receiver.fileTypes.first } as NSArray }
        replace(NSSelectorFromString("receivePromisedFilesAtDestination:options:operationQueue:reader:"), by: receive)
        replace(#selector(getter: NSFilePromiseReceiver.fileNames), by: fileNames)
    }

    private func replace(_ selector: Selector, by block: Any) {
        guard let method = class_getInstanceMethod(NSFilePromiseReceiver.self, selector) else {
            fatalError("AppKit has no \(selector)")
        }
        originals.append((method, method_setImplementation(method, imp_implementationWithBlock(block))))
    }

    private static func type(of name: String) -> String {
        UTType(filenameExtension: URL(filePath: name).pathExtension)?.identifier ?? ""
    }

    /// What the other app puts on the pasteboard.
    public var items: [any NSPasteboardWriting] {
        names.map { NSFilePromiseProvider(fileType: Self.type(of: $0), delegate: self) }
    }

    /// Whether somebody waits for all files.
    public var areAwaited: Bool { receivers.byType.withLock { $0.count } == names.count }

    /// Writes a file, or says that this has failed.
    public func answer(_ name: String, with content: Data?) throws {
        guard let receiver = receivers.byType.withLock({ $0[Self.type(of: name)] }) else { return }
        let file = receiver.folder.appending(path: name)
        try content?.write(to: file)
        receiver.queue.addOperation {
            receiver.read(file as NSURL, content == nil ? CocoaError(.fileWriteUnknown) as NSError : nil)
        }
    }

    public func close() {
        for (method, implementation) in originals { method_setImplementation(method, implementation) }
        originals = []
    }

    public func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "" }

    public func filePromiseProvider(
        _ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// What another app has put on the pasteboard, but does not hand over when somebody wants it.
public final class LostItem: NSObject, NSPasteboardItemDataProvider {
    @MainActor
    public static func make(_ type: UTType) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setDataProvider(LostItem(), forTypes: [.init(type.identifier)])
        return item
    }

    public func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
}

extension NSPasteboardItem {
    /// One thing that another app offers in several types, such as a picture and its address.
    public convenience init(_ contents: KeyValuePairs<UTType, Data>) {
        self.init()
        for (type, data) in contents { setData(data, forType: .init(type.identifier)) }
    }
}
#elseif os(iOS) || os(visionOS)
import SwiftUI
import UIKit
#if os(visionOS)
import simd

/// On a Vision Pro, something can also be dropped onto a model. So since visionOS 27.3, SwiftUI asks every drop with this protocol where it
/// is. UIKit does not publish it, but every drop of the system has it.
@MainActor
@objc(UIEntityDragDropSession)
private protocol EntityDropSession {
    var _manipulatorType: Int { get }
    var _manipulatorSourceGroup: Int { get }
    var _manipulatorOrientationInRealityCoordinateSpace: simd_quatf { get }
    var _serverHitTestedResponder: AnyObject? { get }
    // Both return a point with three numbers, which come back in the same way as the first three of a rectangle.
    func location(inEntity entity: OpaquePointer?) -> CGRect
    func location(inRealityCoordinateSpace space: AnyObject?) -> CGRect
}

extension Drag: @MainActor EntityDropSession {
    fileprivate var _manipulatorType: Int { 0 }
    fileprivate var _manipulatorSourceGroup: Int { 0 }
    fileprivate var _manipulatorOrientationInRealityCoordinateSpace: simd_quatf { simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
    fileprivate var _serverHitTestedResponder: AnyObject? { window.hitTest(location(in: window), with: nil) }
    fileprivate func location(inEntity entity: OpaquePointer?) -> CGRect { .zero }

    fileprivate func location(inRealityCoordinateSpace space: AnyObject?) -> CGRect {
        CGRect(origin: location(in: space as? UIView ?? window), size: .zero)
    }
}
#endif

/// Drags something onto the middle of a window, as UIKit would.
@MainActor
public final class Drag: NSObject, @MainActor UIDropSession {
    public let items: [UIDragItem]
    public let progress = Progress()
    public var progressIndicatorStyle = UIDropSessionProgressIndicatorStyle.none
    public let localDragSession: (any UIDragSession)? = nil
    public let allowsMoveOperation = true
    public let isRestrictedToDraggingApplication = false
    fileprivate let window: UIWindow

    public init(of items: [NSItemProvider], in window: UIWindow) {
        self.items = items.map(UIDragItem.init)
        self.window = window
    }

    public func location(in view: UIView) -> CGPoint {
        view.convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), from: window)
    }

    public func hasItemsConforming(toTypeIdentifiers types: [String]) -> Bool {
        items.contains { types.contains(where: $0.itemProvider.hasItemConformingToTypeIdentifier) }
    }

    public func canLoadObjects(ofClass type: any NSItemProviderReading.Type) -> Bool {
        items.contains { $0.itemProvider.canLoadObject(ofClass: type) }
    }

    public func loadObjects(
        ofClass type: any NSItemProviderReading.Type,
        completion: @escaping ([any NSItemProviderReading]) -> Void
    ) -> Progress { progress }
}

extension HostedWindow {
    /// The interaction in which SwiftUI gets drops.
    public var dropDestination: UIDropInteraction? {
        var views: [UIView] = [hosting.view]
        while let view = views.popLast() {
            for case let interaction as UIDropInteraction in view.interactions { return interaction }
            views += view.subviews
        }
        return nil
    }
}
#endif
