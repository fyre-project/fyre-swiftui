#if os(macOS)
import AppKit
import Foundation

/// Stands in for the clipboard until the test closes it, so that the test can see what has been copied.
///
/// Needs the ``Testing/Trait/oneAtATime`` trait.
@MainActor
public final class Clipboard {
    private let pasteboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
    private let getter: Method
    private let original: IMP

    public init(_ items: [any NSPasteboardWriting] = []) {
        OneAtATimeTrait.requireTurn()
        guard let getter = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)) else {
            fatalError("AppKit has no clipboard")
        }
        let answer: @convention(block) (AnyObject) -> NSPasteboard = { [pasteboard] _ in pasteboard }
        self.getter = getter
        original = method_setImplementation(getter, imp_implementationWithBlock(answer))
        put(items)
    }

    public func put(_ items: [any NSPasteboardWriting]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    public var items: [NSPasteboardItem] { pasteboard.pasteboardItems ?? [] }
    public var text: [String] { items.compactMap { $0.string(forType: .string) } }

    public func close() {
        method_setImplementation(getter, original)
        pasteboard.releaseGlobally()
    }
}

extension FilePage {
    /// Whether the user can choose this command in the Edit menu now.
    public func canEdit(_ command: Selector) -> Bool {
        let item = NSMenuItem(title: "", action: command, keyEquivalent: "")
        return window.window.firstResponder !== window.window && window.hosting.responds(to: command)
            && window.hosting.validateUserInterfaceItem(item)
    }

    /// Chooses a command in the Edit menu, such as Paste. Gives something on the page the keyboard focus first.
    public func edit(_ command: Selector) async -> Bool {
        let canEdit = await waitUntil {
            if window.window.firstResponder === window.window { window.window.selectNextKeyView(nil) }
            return canEdit(command)
        }
        if canEdit { window.hosting.perform(command, with: nil) }
        return canEdit
    }

    /// Who the system asks when a service takes one type of data, or gives another one back.
    public func service(takes: NSPasteboard.PasteboardType?, gives: NSPasteboard.PasteboardType?) -> (any NSServicesMenuRequestor)? {
        if window.window.firstResponder === window.window { window.window.selectNextKeyView(nil) }
        return window.hosting.validRequestor(forSendType: takes, returnType: gives) as? any NSServicesMenuRequestor
    }
}
#endif
