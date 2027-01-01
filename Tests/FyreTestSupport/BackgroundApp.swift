#if os(macOS)
import AppKit

/// Keeps the tests out of the way of whoever works on this Mac.
///
/// The test process never becomes the active app, so it cannot take the keyboard focus. All of its windows are
/// transparent, draw in sRGB and lie below the picture of the desktop, also the sheets, alerts, popovers and lists
/// of suggestions that SwiftUI opens. So nobody sees them or clicks on them.
@MainActor
enum BackgroundApp {
    static func start() { _ = isRunning }

    private static let isRunning: Bool = {
        useOwnHome()
        OwnPasteboards.use()
        let hostedInRunningApp = NSApplication.shared.isRunning
        NSApplication.shared.setActivationPolicy(.prohibited)
        if !hostedInRunningApp {
            NSApplication.shared.finishLaunching()
        }
        hideWindows()
        hidePointer()
        chooseScrollBars()
        noteReleases()
        if !hostedInRunningApp {
            keepRunning()
        }
        return true
    }()

    private nonisolated static let home = FileManager.default.temporaryDirectory.appending(path: "fyre-tests-\(UUID())")

    /// Gives this process a home folder of its own. So the tests neither use the caches and settings of the user nor find what other
    /// tests have saved. At the end, `exit` removes it on any thread, so this belongs to no actor.
    private nonisolated static func useOwnHome() {
        setenv("CFFIXED_USER_HOME", home.path, 1)
        atexit { try? FileManager.default.removeItem(at: BackgroundApp.home) }
    }

    /// When a test turns the wheel of a mouse, AppKit begins to ask the system for events, and each one that comes then stops
    /// the run loop. The process would end, and its exit code would say that all is well. So the tests run in a loop
    /// inside that one, which starts again.
    private static func keepRunning() {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            while true { CFRunLoopRun() }
        }
    }

    /// When somebody has last taken the release of the mouse out of the queue of the app, as a list does, a scroll bar or a text view.
    private(set) static var lastRelease = -TimeInterval.infinity

    private static func noteReleases() {
        typealias Next = @convention(c) (NSApplication, Selector, UInt64, NSDate?, NSString, Bool) -> NSEvent?
        let next = #selector(NSApplication.nextEvent(matching:until:inMode:dequeue:))
        replace(next, in: NSApplication.self, of: Next.self) { real in
            { app, mask, end, mode, isTaken in
                let event = real(app, next, mask, end, mode, isTaken)
                if isTaken, event?.type == .leftMouseUp { lastRelease = ProcessInfo.processInfo.systemUptime }
                return event
            } as @convention(block) (NSApplication, UInt64, NSDate?, NSString, Bool) -> NSEvent?
        }
    }

    private static weak var windowBelowPointer: NSWindow?
    private static var pointer = NSPoint.zero

    /// Tells `window` where the pointer of the test is.
    static func movePointer(to location: NSPoint, in window: NSWindow) {
        windowBelowPointer = window
        pointer = location
    }

    /// The windows are on the screen, so the real pointer can be over one of them. AppKit and SwiftUI ask for it.
    private static func hidePointer() {
        typealias GetLocation = @convention(c) (NSWindow, Selector) -> NSPoint
        replace(#selector(getter: NSWindow.mouseLocationOutsideOfEventStream), of: GetLocation.self) { _ in
            { $0 === windowBelowPointer ? pointer : NSPoint(x: -1, y: -1) } as @convention(block) (NSWindow) -> NSPoint
        }
    }

    /// The scroll bars that a test has chosen with ``withScrollBars(_:_:)``.
    fileprivate(set) static var scrollBars: NSScroller.Style?

    private static func chooseScrollBars() {
        typealias GetStyle = @convention(c) (AnyClass, Selector) -> NSScroller.Style
        let getStyle = #selector(getter: NSScroller.preferredScrollerStyle)
        // A class method belongs to the class of the class.
        guard let owner = object_getClass(NSScroller.self) else { return }
        replace(getStyle, in: owner, of: GetStyle.self) { real in
            { scrollBars ?? real($0, getStyle) } as @convention(block) (AnyClass) -> NSScroller.Style
        }
    }

    private static func hideWindows() {
        // AppKit also changes alpha and level after it has created a window.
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
        // As a precaution, also clamp setColorSpace: to sRGB in case a window's color space is changed after creation.
        typealias SetColorSpace = @convention(c) (NSWindow, Selector, NSColorSpace?) -> Void
        let setColorSpace = #selector(setter: NSWindow.colorSpace)
        replace(setColorSpace, of: SetColorSpace.self) { real in
            { window, _ in real(window, setColorSpace, NSColorSpace.sRGB) } as @convention(block) (NSWindow, NSColorSpace?) -> Void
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
                    window.ignoresMouseEvents = true
                    window.colorSpace = .sRGB
                }
                return created
            } as @convention(block) (UnsafeRawPointer, NSRect, UInt, UInt, Bool) -> UnsafeRawPointer?
        }
    }

    /// Puts the block that `makeBlock` returns in the place of a method. It gets the real method.
    private static func replace<Method>(
        _ selector: Selector, in owner: AnyClass = NSWindow.self, of type: Method.Type, by makeBlock: (Method) -> Any
    ) {
        guard let method = class_getInstanceMethod(owner, selector) else {
            preconditionFailure("\(owner) has no method \(selector)")
        }
        let real = unsafeBitCast(method_getImplementation(method), to: type)
        method_setImplementation(method, imp_implementationWithBlock(makeBlock(real)))
    }
}

/// Gives every scroll view that is new while `body` runs these scroll bars, whatever this Mac has. With a mouse, or with the setting "Show scroll bars:
/// Always", they are always there and take room (`legacy`). With a trackpad, they lie on the page while somebody scrolls (`overlay`).
@MainActor
public func withScrollBars(_ style: NSScroller.Style, _ body: @MainActor () async throws -> Void) async rethrows {
    let last = BackgroundApp.scrollBars
    BackgroundApp.scrollBars = style
    defer { BackgroundApp.scrollBars = last }
    try await body()
}
#endif
