#if os(macOS)
import AppKit
import SwiftUI
import Testing

/// A SwiftUI view in a real window that nobody sees.
///
/// Someone may be working on this Mac. So the test process never becomes the active app, never takes the
/// keyboard focus, and plays no sound. The window only says that it has the focus, because SwiftUI asks for it.
///
/// Windows share the main run loop, so the test's suite needs the ``Testing/Trait/oneAtATime`` trait.
@MainActor
public final class HostedWindow<Content: View> {
    public let window: NSWindow
    public let hosting: NSHostingView<HostedRoot<Content>>

    /// Whether SwiftUI has shown the view.
    public var hasAppeared: Bool { hosting.rootView.hasAppeared }

    private var areasBelowPointer: [NSTrackingArea] = []

    public init(_ rootView: Content, size: CGSize, colorScheme: ColorScheme = .light, allowsFocus: Bool = true) {
        OneAtATimeTrait.requireTurn()
        _ = isSilent
        hosting = NSHostingView(rootView: HostedRoot(content: rootView))
        hosting.frame = NSRect(origin: .zero, size: size)
        // The content does not change the size of the window.
        hosting.sizingOptions = []
        window = InvisibleWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderBack(nil)
        layout()
        if !allowsFocus { window.makeFirstResponder(nil) }
    }

    /// Says that other windows are in front of all of this one, or no longer.
    public func setCovered(_ isCovered: Bool) { (window as? InvisibleWindow)?.isCovered = isCovered }

    /// Lays out and draws whatever has changed.
    public func layout() {
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    /// What the window shows now, without its title bar.
    public func draw() -> Drawing? {
        layout()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap.cgImage.flatMap { Drawing($0, scale: window.backingScaleFactor) }
    }

    /// Clicks the middle of `frame`, measured from the top left corner of the window's content.
    public func click(content frame: CGRect) {
        click(NSPoint(x: frame.midX, y: contentHeight - frame.midY))
    }

    /// Clicks the middle of `frame` in SwiftUI's global coordinates, which start above the title bar.
    public func click(global frame: CGRect) {
        let titleBarHeight = window.frame.height - window.contentLayoutRect.height
        click(NSPoint(x: frame.midX, y: contentHeight - frame.midY + titleBarHeight))
    }

    /// Presses a key and lets it go. The view with the keyboard focus gets it.
    public func press(_ key: KeyEquivalent) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = keyEvent(type, typing: String(key.character), in: window) { window.sendEvent(event) }
        }
    }

    /// Presses the keys of a shortcut. The app asks its windows for that before the view with the keyboard focus gets a key.
    public func pressShortcut(_ key: KeyEquivalent, modifiers: NSEvent.ModifierFlags = []) {
        let event = keyEvent(.keyDown, typing: String(key.character), modifiers: modifiers, in: window)
        if let event { window.performKeyEquivalent(with: event) }
    }

    /// Sends one event of the keyboard as the system does: the app sees it first, and then the view with the keyboard
    /// focus in this window, or in a sheet of it. `keyCode` says where the key is, such as `kVK_ANSI_C`.
    ///
    /// The app itself carries out shortcuts and arrow keys, so the view gets those twice.
    public func send(
        _ type: NSEvent.EventType,
        typing characters: String = "",
        keyCode: Int = 0,
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false,
        to sheet: NSWindow? = nil
    ) {
        let window = sheet ?? window
        let event = keyEvent(
            type, typing: characters, keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, in: window
        )
        guard let event else { return }
        // A field also looks at the current event of the app, for example to press the default button with Return.
        NSApplication.shared.postEvent(event, atStart: true)
        _ = NSApplication.shared.nextEvent(matching: .init(type: type), until: nil, inMode: .default, dequeue: true)
        NSApplication.shared.sendEvent(event)
        // The app passes a letter on only to a window that really has the keyboard focus.
        window.sendEvent(event)
    }

    private func keyEvent(
        _ type: NSEvent.EventType,
        typing characters: String,
        keyCode: Int = 0,
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false,
        in window: NSWindow
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isRepeat,
            keyCode: UInt16(keyCode)
        )
    }

    /// Moves the pointer to a point in SwiftUI's global coordinates, which start above the title bar, or out of the
    /// window. Only this window hears of it, or one that it has opened: the real pointer stays where it is. If another app has
    /// a window in front there (`isCovered`), this one only hears that the pointer has left it.
    public func movePointer(to point: CGPoint?, in opened: NSWindow? = nil, isCovered: Bool = false) {
        _ = isPointerVisible
        layout()
        let window = opened ?? window
        let frameView = window.contentView?.superview ?? hosting
        let location = point.map { NSPoint(x: $0.x, y: frameView.bounds.height - $0.y) } ?? NSPoint(x: -1, y: -1)
        BackgroundApp.movePointer(to: location, in: window)
        let areas = isCovered ? [] : trackingAreas(at: location, in: frameView)
        for area in areasBelowPointer where !areas.contains(area) {
            (area.owner as? NSResponder)?.mouseExited(with: PointerEvent(.mouseExited, at: location, in: area))
        }
        for area in areas {
            let owner = area.owner as? NSResponder
            if !areasBelowPointer.contains(area) {
                owner?.mouseEntered(with: PointerEvent(.mouseEntered, at: location, in: area))
            }
            if area.options.contains(.mouseMoved) {
                owner?.mouseMoved(with: PointerEvent(.mouseMoved, at: location, in: area))
            }
        }
        areasBelowPointer = areas
    }

    /// The parts of the views that want to hear of a pointer at `location`.
    private func trackingAreas(at location: NSPoint, in frameView: NSView) -> [NSTrackingArea] {
        var areas: [NSTrackingArea] = []
        var views = [frameView]
        while let view = views.popLast() {
            guard !view.isHidden else { continue }
            views += view.subviews
            // AppKit does this later, when it next draws the window.
            view.updateTrackingAreas()
            areas += view.trackingAreas.filter { area in
                let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                return area.options.contains(.mouseEnteredAndExited) && rect.contains(view.convert(location, from: nil))
            }
        }
        return areas
    }

    /// Scrolls down as the wheel of a mouse does, or as fingers that stay on a trackpad. Waits until the view has moved, if
    /// it can move there.
    public func scroll(
        _ scrollView: NSScrollView,
        by distance: Int32,
        isTouching: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let clip = scrollView.contentView
        let start = clip.bounds.origin
        let goal = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: CGFloat(distance))).origin
        turnWheel(of: scrollView, by: distance, isTouching: isTouching)
        layout()
        guard goal != start else { return }
        let hasMoved = await waitUntil {
            guard clip.bounds.origin == start else { return true }
            // On a busy Mac, AppKit can end a turn of the wheel before the view has moved. An event that scrolls by nothing puts
            // the end off.
            if !isTouching { turnWheel(of: scrollView, by: 0) }
            return false
        }
        #expect(hasMoved, "The wheel has not moved the view", sourceLocation: sourceLocation)
    }

    private func turnWheel(of scrollView: NSScrollView, by distance: Int32, isTouching: Bool = false) {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -distance, wheel2: 0, wheel3: 0
        )
        if isTouching {
            event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(NSEvent.Phase.began.rawValue))
        }
        if let event = event.flatMap(NSEvent.init) { scrollView.scrollWheel(with: event) }
    }

    public func close() {
        if let first = window.attachedSheet {
            for sheet in sequence(first: first, next: \.attachedSheet).reversed() {
                sheet.sheetParent?.endSheet(sheet)
                sheet.contentView = nil
                sheet.orderOut(nil)
            }
        }
        window.contentView = nil
        window.orderOut(nil)
    }

    private var contentHeight: CGFloat {
        window.contentView?.bounds.height ?? window.contentLayoutRect.height
    }

    private func click(_ point: NSPoint) { drag(from: point, along: []) }

    /// Presses the mouse at a point of the window, moves it to others, and lets it go at the last one.
    public func drag(from start: NSPoint, along path: [NSPoint]) {
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
            mouseEventCount += 1
            return NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: mouseEventCount,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        let press = event(.leftMouseDown, at: start)
        let moves = (path.map { event(.leftMouseDragged, at: $0) } + [event(.leftMouseUp, at: path.last ?? start)]).compactMap(\.self)
        // Some controls, such as a scroll bar, take the next events out of the queue themselves while the mouse is down. So these are there before.
        for event in moves { NSApplication.shared.postEvent(event, atStart: false) }
        press.map(window.sendEvent)
        // All others get them from the window. This does not take them out of the queue: AppKit ends every press in the app two seconds after
        // somebody has done that, also one in another window.
        let kinds: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        let last = NSApplication.shared.currentEvent.flatMap { kinds.contains(.init(type: $0.type)) ? $0.eventNumber : nil } ?? 0
        NSApplication.shared.discardEvents(matching: kinds, before: nil)
        for event in moves where event.eventNumber > last { window.sendEvent(event) }
    }

    /// Sends one event of the mouse as the system does: the app sees it first, and then this window.
    public func send(_ type: NSEvent.EventType, at point: NSPoint, clickCount: Int = 1) {
        mouseEventCount += 1
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: mouseEventCount, clickCount: clickCount, pressure: 1
        )
        event.map(NSApplication.shared.sendEvent)
    }

    /// Pinches on a trackpad with the pointer at `point`, or turns two fingers there (`.rotate`). The app sees it first.
    public func pinch(at point: NSPoint, _ type: NSEvent.EventType = .magnify) {
        for phase in [NSEvent.Phase.began, .changed, .changed, .ended] {
            let event = PinchEvent(type, phase, at: point, in: window)
            NSApplication.shared.sendEvent(event)
            window.sendEvent(event)
        }
    }
}

/// Each event of the mouse has a number of its own, so that it is clear which ones a control has taken.
@MainActor private var mouseEventCount = 0

/// Waits until a long press can last. A test calls this before it presses the mouse for that.
///
/// Two seconds after a control has taken the release of the mouse out of the queue of the app, AppKit ends every press in the app, also in the
/// window of the next test.
@MainActor
public func waitUntilPressCanLast() async {
    _ = await waitUntil { ProcessInfo.processInfo.systemUptime > BackgroundApp.lastRelease + 2.5 }
}

/// AppKit plays the alert sound for each key that no view uses, or that comes while no window really has the keyboard
/// focus. So this process has no access to the sound service of the system.
private let isSilent: Void = {
    typealias SandboxInit = @convention(c) (
        UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    ) -> Int32
    // The headers call it deprecated, but nothing else does this.
    guard let function = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init") else { return }
    var error: UnsafeMutablePointer<CChar>?
    _ = unsafeBitCast(function, to: SandboxInit.self)(
        #"(version 1) (allow default) (deny mach-lookup (global-name "com.apple.audio.SystemSoundServer-OSX"))"#, 0, &error
    )
}()

/// While the real pointer is hidden, SwiftUI hears of none. macOS hides it whenever somebody types on this Mac.
private let isPointerVisible: Void = {
    guard let isHidden = class_getClassMethod(NSCursor.self, NSSelectorFromString("_isHidden")) else { return }
    let never: @convention(block) (AnyObject) -> Bool = { _ in false }
    method_setImplementation(isHidden, imp_implementationWithBlock(never))
}()

/// SwiftUI only takes an event of the pointer that names its own tracking area. AppKit has no other way to make one.
private final class PointerEvent: NSEvent {
    private var kind = EventType.mouseMoved
    private var location = NSPoint.zero
    private var area: NSTrackingArea?
    private let time = ProcessInfo.processInfo.systemUptime

    convenience init(_ kind: EventType, at location: NSPoint, in area: NSTrackingArea) {
        self.init()
        self.kind = kind
        self.location = location
        self.area = area
    }

    override var type: EventType { kind }
    override var locationInWindow: NSPoint { location }
    override var trackingArea: NSTrackingArea? { area }
    override var timestamp: TimeInterval { time }
    override var modifierFlags: ModifierFlags { [] }
}

/// AppKit has no way to make one.
private final class PinchEvent: NSEvent {
    private var kind = EventType.magnify
    private var step = Phase.began
    private var location = NSPoint.zero
    private weak var target: NSWindow?
    private var number = 0
    private let time = ProcessInfo.processInfo.systemUptime

    @MainActor
    convenience init(_ kind: EventType, _ step: Phase, at location: NSPoint, in target: NSWindow) {
        self.init()
        (self.kind, self.step, self.location, self.target, number) = (kind, step, location, target, target.windowNumber)
    }

    override var type: EventType { kind }
    override var subtype: EventSubtype { .applicationActivated }
    override var phase: Phase { step }
    override var locationInWindow: NSPoint { location }
    override var window: NSWindow? { target }
    override var windowNumber: Int { number }
    override var timestamp: TimeInterval { time }
    override var modifierFlags: ModifierFlags { [] }
    override var magnification: CGFloat { step == .changed ? 0.5 : 0 }
    override var rotation: Float { step == .changed ? 30 : 0 }
    // AppKit asks its own events more than is public.
    @objc(_isTouchesEnded) private var isTouchesEnded: Bool { step == .ended }
}

/// A window that nobody sees, and that says it has the keyboard focus.
///
/// It has two pixels per point on every display. So the drawings are the same on every Mac.
private final class InvisibleWindow: NSWindow {
    /// Whether other windows are in front of all of it, as far as anyone can ask.
    var isCovered = false {
        didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) }
    }

    override var backingScaleFactor: CGFloat { 2 }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { isCovered ? [] : .visible }
}
#elseif canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// The scene of the app that runs the tests.
@MainActor
public var sceneOfApp: UIWindowScene {
    guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else {
        preconditionFailure("The app that runs the tests has no scene")
    }
    return scene
}

/// A SwiftUI view in a real window.
///
/// Windows compete for the keyboard focus and for the main run loop, so the test's suite needs the
/// ``Testing/Trait/oneAtATime`` trait.
@MainActor
public final class HostedWindow<Content: View> {
    public let window: UIWindow
    public let hosting: UIHostingController<HostedRoot<Content>>

    /// Whether SwiftUI has shown the view.
    public var hasAppeared: Bool { hosting.rootView.hasAppeared }

    public init(_ rootView: Content, size: CGSize, colorScheme: ColorScheme = .light, allowsFocus: Bool = true) {
        OneAtATimeTrait.requireTurn()
        // Nobody touches the device while tests run. After some minutes it would lock itself, and the system ends the app.
        UIApplication.shared.isIdleTimerDisabled = true
        hosting = UIHostingController(rootView: HostedRoot(content: rootView))
        #if os(tvOS)
        window = RemoteWindow(windowScene: sceneOfApp)
        #else
        window = UIWindow(windowScene: sceneOfApp)
        #endif
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        #if os(tvOS)
        // A page has no background there, and a button takes on the color of what is behind it.
        window.backgroundColor = colorScheme == .dark ? .black : .white
        // Otherwise the first button or text field gets the focus, and grows.
        window.isUserInteractionEnabled = allowsFocus
        #endif
        window.rootViewController = hosting
        window.makeKeyAndVisible()
        layout()
    }

    /// Lays out whatever has changed.
    public func layout() {
        hosting.view.frame = window.bounds
        hosting.view.setNeedsLayout()
        hosting.view.layoutIfNeeded()
    }

    /// What the window shows now. On visionOS, a sheet or a cover has a window of its own, so this draws the one in front.
    public func draw() -> Drawing? {
        layout()
        #if os(visionOS)
        let target = sequence(first: hosting as UIViewController, next: \.presentedViewController)
            .compactMap { $0.viewIfLoaded?.window }
            .last ?? window
        if target !== window { target.layoutIfNeeded() }
        #else
        let target = window
        #endif
        guard !target.bounds.isEmpty else { return nil }
        var isDrawn = false
        let image = UIGraphicsImageRenderer(bounds: target.bounds).image { _ in
            isDrawn = target.drawHierarchy(in: target.bounds, afterScreenUpdates: true)
        }
        return isDrawn ? image.cgImage.flatMap { Drawing($0, scale: image.scale) } : nil
    }

    #if os(tvOS)
    /// Moves the focus to something else, as the remote does.
    public func moveFocus(to item: any UIFocusItem) {
        (window as? RemoteWindow)?.moveFocus(to: item)
    }
    #endif

    #if os(iOS)
    private let pointer = PointerTouch()
    private var recognizersBelowPointer: [UIGestureRecognizer] = []

    /// Moves the pointer to a point in the window, or out of it. The `hover()` of a UI test does nothing in a simulator.
    public func movePointer(to point: CGPoint?) {
        layout()
        pointer.place = point ?? CGPoint(x: -1, y: -1)
        let view = point.flatMap { window.hitTest($0, with: nil) }
        let views = view.map { Array(sequence(first: $0, next: \.superview)) } ?? []
        // The recognizers of UIKit itself ask the touch for more.
        let recognizers = views.flatMap { $0.gestureRecognizers ?? [] }
            .filter { $0 is UIHoverGestureRecognizer && NSStringFromClass(type(of: $0)).hasPrefix("SwiftUI") }
        for recognizer in recognizersBelowPointer where !recognizers.contains(recognizer) {
            tell(recognizer, "_hoverExited:withEvent:")
        }
        for recognizer in recognizers {
            let isNew = !recognizersBelowPointer.contains(recognizer)
            tell(recognizer, isNew ? "_hoverEntered:withEvent:" : "_hoverMoved:withEvent:")
        }
        recognizersBelowPointer = recognizers
    }

    private func tell(_ recognizer: UIGestureRecognizer, _ message: String) {
        recognizer.perform(NSSelectorFromString(message), with: NSSet(object: pointer), with: UIEvent())
    }
    #endif

    public func close() {
        window.isHidden = true
        #if os(tvOS)
        // While something moves, UIKit locks the focus, and for good if a stack goes away in the middle of a push. So whatever still
        // moves comes to its end at once, and the content goes after that.
        window.layer.speed = 1_000
        #endif
        #if os(tvOS) || os(visionOS)
        // On a Vision Pro, SwiftUI ends the app if a window loses its content while a sheet still opens in it, also without a page (#496).
        if isMoving {
            Task {
                _ = await waitUntil { !isMoving }
                window.rootViewController = nil
            }
            return
        }
        #endif
        window.rootViewController = nil
    }

    /// Whether a page, a sheet or an alert still opens or closes.
    public var isMoving: Bool { controllers.contains { $0.transitionCoordinator != nil } }

    /// Whether a page of a native stack slides. While an alert closes, a stack names the transition of the alert, and never its own. So this
    /// also looks whether a page is somewhere else on the screen than where it belongs.
    public var isSliding: Bool {
        controllers.contains { controller in
            guard let stack = controller as? UINavigationController else { return false }
            if let transition = stack.transitionCoordinator, transition.isAnimated, transition.containerView.isDescendant(of: stack.view) { return true }
            guard let page = stack.topViewController?.viewIfLoaded, page.window === window, let shown = page.layer.presentation(),
                  let screen = window.layer.presentation() else { return false }
            return abs(shown.convert(CGPoint.zero, to: screen).x - page.convert(CGPoint.zero, to: window).x) > 1
        }
    }

    /// Whether tabs are on the screen, or behind something else.
    public var hasTabs: Bool { controllers.contains { $0 is UITabBarController } }

    /// How many pages the first native stack has. While the last one still slides away, it does not count any more.
    public var pagesInStack: Int? { controllers.lazy.compactMap { $0 as? UINavigationController }.first?.viewControllers.count }

    /// The same for the stack that has the most. A split view has one for each column.
    public var mostPagesInStack: Int { controllers.compactMap { ($0 as? UINavigationController)?.viewControllers.count }.max() ?? 0 }

    /// All controllers in the window, from the outside to the inside.
    private var controllers: [UIViewController] {
        var all: [UIViewController] = [hosting], index = 0
        while index < all.count {
            // A controller also names what the ones around it have presented.
            all += (all[index].children + [all[index].presentedViewController].compactMap(\.self)).filter { !all.contains($0) }
            index += 1
        }
        return all
    }
}

/// Returns when the system has shown a frame with everything that has changed until now.
@MainActor
public func waitForFrame() async {
    await withCheckedContinuation { end in
        let clock = FrameClock(end: end)
        CADisplayLink(target: clock, selector: #selector(FrameClock.tick)).add(to: .main, forMode: .common)
    }
}

@MainActor
private final class FrameClock: NSObject {
    private let end: CheckedContinuation<Void, Never>
    private var ticks = 0

    init(end: CheckedContinuation<Void, Never>) { self.end = end }

    @objc func tick(_ link: CADisplayLink) {
        ticks += 1
        // The first one can come before the changes are on their way to the screen.
        guard ticks == 2 else { return }
        link.invalidate()
        end.resume()
    }
}

#if os(tvOS)
/// A window in which a test can move the focus. UIKit only does that for something around the view that has the focus now.
private final class RemoteWindow: UIWindow {
    private var goal: (any UIFocusItem)?

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        goal.map { [$0] } ?? super.preferredFocusEnvironments
    }

    func moveFocus(to item: any UIFocusItem) {
        goal = item
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        goal = nil
    }
}
#endif

#if os(iOS)
/// What UIKit makes for a pointer. The recognizer of SwiftUI only asks it where it is, and when.
private final class PointerTouch: UITouch {
    var place = CGPoint.zero

    override func location(in view: UIView?) -> CGPoint { view?.convert(place, from: nil) ?? place }
    override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
#endif
#endif

#if !os(watchOS)
extension HostedWindow {
    /// Lets the view use the whole window. What an iPhone keeps clear for its status bar would take up all of a small one.
    public func ignoreSafeArea() {
        #if os(macOS)
        hosting.safeAreaRegions = []
        #else
        // A stack has controllers of its own, which only take this from the one around them.
        let space = window.safeAreaInsets
        hosting.additionalSafeAreaInsets = UIEdgeInsets(
            top: -space.top, left: -space.left, bottom: -space.bottom, right: -space.right
        )
        #endif
    }
}
#endif
