#if os(macOS) || os(iOS) || os(visionOS)
import Foundation
import ObjectiveC
import PhotosUI
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

/// Keeps the photos of whoever runs the test out of SwiftUI's photo picker. The picker opens and closes as always, but it is
/// empty, and the test says what the user chooses in it.
@MainActor
public final class EmptyPhotoPicker {
    private let method: Method
    private let connect: IMP

    public init() throws {
        // This connects the picker with the photo library.
        let selector = NSSelectorFromString("_setupExtension:error:completionHandler:")
        method = try #require(class_getInstanceMethod(PHPickerViewController.self, selector))
        let nothing: @convention(block) (AnyObject, AnyObject?, AnyObject?, AnyObject?) -> Void = { _, _, _, _ in }
        connect = method_setImplementation(method, imp_implementationWithBlock(nothing))
    }

    /// Brings the photos back.
    public func close() {
        method_setImplementation(method, connect)
    }
}

extension HostedWindow {
    /// SwiftUI's photo picker, as long as it is open in this window.
    public var photoPicker: PHPickerViewController? {
        #if os(macOS)
        var views = [window.attachedSheet?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let picker = view.nextResponder as? PHPickerViewController { return picker }
            views += view.subviews
        }
        return nil
        #else
        // It stands in a sheet of SwiftUI.
        var controllers = [hosting.presentedViewController].compactMap(\.self)
        while let controller = controllers.popLast() {
            if let picker = controller as? PHPickerViewController { return picker }
            controllers += controller.children
        }
        return nil
        #endif
    }

    /// Chooses these photos in the open picker and taps "Add". Without any, it taps "Cancel". `picker` is one that stands
    /// inside of the page.
    public func choose(_ photos: [NSItemProvider], in picker: PHPickerViewController? = nil) throws {
        let picker = try #require(picker ?? photoPicker)
        // Only the system can create one, so there is no public way.
        let type = try #require(NSClassFromString("PHPickerResult") as? NSObject.Type)
        let initializer = NSSelectorFromString("_initWithItemProvider:itemIdentifier:")
        let results = photos.map { photo in
            let result = type.perform(NSSelectorFromString("alloc")).takeUnretainedValue()
            return result.perform(initializer, with: photo, with: photo.suggestedName).takeUnretainedValue()
        }
        let delegate = try #require(picker.value(forKey: "delegate") as? NSObject)
        delegate.perform(NSSelectorFromString("picker:didFinishPicking:"), with: picker, with: results as NSArray)
        // Since 27.3, SwiftUI then hears which button it was.
        let button = NSSelectorFromString(photos.isEmpty ? "pickerDidPerformSecondaryAction:" : "pickerDidPerformPrimaryAction:")
        if delegate.responds(to: button) { delegate.perform(button, with: picker) }
    }
}

/// A photo or another file that comes when the test says so, as if it had to come from iCloud first.
public final class SlowPhoto: Sendable {
    private final class Loading: Sendable {
        let finish = Mutex<(@Sendable (URL?, Bool, (any Error)?) -> Void)?>(nil)
        let isCancelled = Mutex(false)
    }

    nonisolated(unsafe) public let provider = NSItemProvider()
    private let file: URL
    private let loading = Loading()

    /// With `answersOnce`, nobody gets the file who asks a second time. That is so after a drop: on an iPhone, it is over then,
    /// and on a Mac, SwiftUI hands over a promised file only once.
    public init(_ file: URL, type: UTType = .png, answersOnce: Bool = false) {
        self.file = file
        provider.suggestedName = file.lastPathComponent
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { [loading] finish in
            let isTooLate = loading.finish.withLock { waiting in
                if answersOnce, waiting != nil { return true }
                waiting = finish
                return false
            }
            if isTooLate {
                finish(nil, false, CocoaError(.fileReadUnknown))
                return nil
            }
            let progress = Progress(totalUnitCount: 1)
            progress.cancellationHandler = { loading.isCancelled.withLock { $0 = true } }
            return progress
        }
    }

    /// Whether somebody waits for it.
    public var isLoading: Bool { loading.finish.withLock { $0 != nil } && !isCancelled }
    /// Whether somebody has waited for it, and does not any more.
    public var isCancelled: Bool { loading.isCancelled.withLock { $0 } }

    public func arrive() { loading.finish.withLock { $0 }?(file, false, nil) }
    public func fail() { loading.finish.withLock { $0 }?(nil, false, CocoaError(.fileReadUnknown)) }
}
#endif
