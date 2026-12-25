#if os(macOS)
import AppKit

/// Pasteboards of this test process alone, in the place of those that all apps share.
///
/// So no test changes what the user has copied, whatever the code does that it runs. A test that wants to know what has been copied
/// uses a ``Clipboard``.
@MainActor
enum OwnPasteboards {
    static func use() { _ = isInUse }

    /// AppKit itself uses these for copying, dragging and searching.
    private nonisolated(unsafe) static let own = Dictionary(uniqueKeysWithValues: [
        NSPasteboard.Name.general, .drag, .find, .font, .ruler,
    ].map { ($0, NSPasteboard.withUniqueName()) })

    private static let isInUse: Bool = {
        typealias Open = @convention(c) (AnyObject, Selector, NSString) -> NSPasteboard
        let open = #selector(NSPasteboard.init(name:))
        guard let general = own[.general],
              let generalGetter = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)),
              let opener = class_getClassMethod(NSPasteboard.self, open)
        else { preconditionFailure("NSPasteboard has no method that this knows") }
        let answer: @convention(block) (AnyObject) -> NSPasteboard = { _ in general }
        method_setImplementation(generalGetter, imp_implementationWithBlock(answer))
        let openReal = unsafeBitCast(method_getImplementation(opener), to: Open.self)
        let openOwn: @convention(block) (AnyObject, NSString) -> NSPasteboard = { type, name in
            own[NSPasteboard.Name(name as String)] ?? openReal(type, open, name)
        }
        method_setImplementation(opener, imp_implementationWithBlock(openOwn))
        removeAtExit()
        return true
    }()

    /// The system keeps a pasteboard until somebody releases it. `exit` can run this on any thread, so it belongs to no actor.
    private nonisolated static func removeAtExit() {
        atexit { for pasteboard in OwnPasteboards.own.values { pasteboard.releaseGlobally() } }
    }
}
#elseif os(iOS) || os(visionOS)
import UIKit

/// A pasteboard of this test process alone, in the place of the one that all apps share, and all devices of the user.
@MainActor
enum OwnPasteboards {
    static func use() { _ = isInUse }

    private static let isInUse: Bool = {
        typealias Open = @convention(c) (AnyObject, Selector, NSString, Bool) -> UIPasteboard?
        let own = UIPasteboard.withUniqueName(), open = #selector(UIPasteboard.init(name:create:))
        guard let generalGetter = class_getClassMethod(UIPasteboard.self, #selector(getter: UIPasteboard.general)),
              let opener = class_getClassMethod(UIPasteboard.self, open)
        else { preconditionFailure("UIPasteboard has no method that this knows") }
        let answer: @convention(block) (AnyObject) -> UIPasteboard = { _ in own }
        method_setImplementation(generalGetter, imp_implementationWithBlock(answer))
        let openReal = unsafeBitCast(method_getImplementation(opener), to: Open.self)
        let openOwn: @convention(block) (AnyObject, NSString, Bool) -> UIPasteboard? = { type, name, isNew in
            name as String == UIPasteboard.Name.general.rawValue ? own : openReal(type, open, name, isNew)
        }
        method_setImplementation(opener, imp_implementationWithBlock(openOwn))
        return true
    }()
}
#endif
