#if os(macOS)
import AppKit

/// Keeps the tests out of the way of whoever works on this Mac.
///
/// The test process never becomes the active app, so it cannot take the keyboard focus. All of its windows
/// are transparent, also the sheets, popovers and alerts that SwiftUI opens.
@MainActor
enum BackgroundApp {
    static func start() { _ = isRunning }

    private static let isRunning: Bool = {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.finishLaunching()
        makeNewWindowsTransparent()
        return true
    }()

    private static func makeNewWindowsTransparent() {
        let create = #selector(NSWindow.init(contentRect:styleMask:backing:defer:))
        guard let method = class_getInstanceMethod(NSWindow.self, create) else {
            preconditionFailure("NSWindow has another initializer now")
        }
        typealias Create = @convention(c) (UnsafeRawPointer, Selector, NSRect, UInt, UInt, Bool) -> UnsafeRawPointer?
        let realCreate = unsafeBitCast(method_getImplementation(method), to: Create.self)
        let createTransparent: @convention(block) (UnsafeRawPointer, NSRect, UInt, UInt, Bool) -> UnsafeRawPointer? = {
            let created = realCreate($0, create, $1, $2, $3, $4)
            if let created {
                let window = Unmanaged<NSWindow>.fromOpaque(created).takeUnretainedValue()
                window.alphaValue = 0
                window.ignoresMouseEvents = true
            }
            return created
        }
        method_setImplementation(method, imp_implementationWithBlock(createTransparent))
    }
}
#endif
