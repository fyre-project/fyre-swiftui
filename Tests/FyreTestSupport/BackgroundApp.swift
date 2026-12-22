#if os(macOS)
import AppKit

/// Keeps the tests out of the way of whoever works on this Mac.
///
/// The test process never becomes the active app, so it cannot take the keyboard focus. All of its windows are
/// transparent and lie below the picture of the desktop, also the sheets, alerts and lists of suggestions that
/// SwiftUI opens. So nobody sees them or clicks on them.
@MainActor
enum BackgroundApp {
    static func start() { _ = isRunning }

    private static let isRunning: Bool = {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.finishLaunching()
        hideWindows()
        return true
    }()

    private static func hideWindows() {
        // AppKit also changes these two after it has created a window.
        typealias SetAlpha = @convention(c) (NSWindow, Selector, CGFloat) -> Void
        let setAlpha = #selector(setter: NSWindow.alphaValue)
        replace(setAlpha, of: SetAlpha.self) { real in
            { window, _ in real(window, setAlpha, 0) } as @convention(block) (NSWindow, CGFloat) -> Void
        }
        typealias SetLevel = @convention(c) (NSWindow, Selector, Int) -> Void
        let setLevel = #selector(setter: NSWindow.level)
        let belowDesktop = Int(CGWindowLevelForKey(.minimumWindow))
        replace(setLevel, of: SetLevel.self) { real in
            { window, _ in real(window, setLevel, belowDesktop) } as @convention(block) (NSWindow, Int) -> Void
        }

        typealias Create = @convention(c) (UnsafeRawPointer, Selector, NSRect, UInt, UInt, Bool) -> UnsafeRawPointer?
        let create = #selector(NSWindow.init(contentRect:styleMask:backing:defer:))
        replace(create, of: Create.self) { real in
            {
                let created = real($0, create, $1, $2, $3, $4)
                if let created {
                    let window = Unmanaged<NSWindow>.fromOpaque(created).takeUnretainedValue()
                    window.alphaValue = 0
                    window.level = .normal
                }
                return created
            } as @convention(block) (UnsafeRawPointer, NSRect, UInt, UInt, Bool) -> UnsafeRawPointer?
        }
    }

    /// Puts the block that `makeBlock` returns in the place of a method of `NSWindow`. It gets the real method.
    private static func replace<Method>(_ selector: Selector, of type: Method.Type, by makeBlock: (Method) -> Any) {
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else {
            preconditionFailure("NSWindow has no method \(selector)")
        }
        let real = unsafeBitCast(method_getImplementation(method), to: type)
        method_setImplementation(method, imp_implementationWithBlock(makeBlock(real)))
    }
}
#endif
