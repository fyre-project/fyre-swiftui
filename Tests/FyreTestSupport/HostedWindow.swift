#if os(macOS)
import AppKit
import SwiftUI

/// A SwiftUI view in a real window that nobody sees.
///
/// Someone may be working on this Mac. So the test process never becomes the active app, and never takes
/// the keyboard focus. The window only says that it has the focus, because SwiftUI asks for it.
///
/// Windows share the main run loop, so the test's suite needs the ``Testing/Trait/oneAtATime`` trait.
@MainActor
public final class HostedWindow<Content: View> {
    public let window: NSWindow
    public let hosting: NSHostingView<HostedRoot<Content>>

    /// Whether SwiftUI has shown the view.
    public var hasAppeared: Bool { hosting.rootView.hasAppeared }

    public init(_ rootView: Content, size: CGSize, colorScheme: ColorScheme = .light) {
        OneAtATimeTrait.requireTurn()
        hosting = NSHostingView(rootView: HostedRoot(content: rootView))
        hosting.frame = NSRect(origin: .zero, size: size)
        window = InvisibleWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderBack(nil)
        layout()
    }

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
        return bitmap.cgImage.flatMap(Drawing.init)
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
        let characters = String(key.character)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: 0
            )
            if let event { window.sendEvent(event) }
        }
    }

    /// Scrolls down as the wheel of a mouse does, or as fingers that stay on a trackpad.
    public func scroll(_ scrollView: NSScrollView, by distance: Int32, isTouching: Bool = false) {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -distance, wheel2: 0, wheel3: 0
        )
        if isTouching {
            event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(NSEvent.Phase.began.rawValue))
        }
        if let event = event.flatMap(NSEvent.init) { scrollView.scrollWheel(with: event) }
        layout()
    }

    public func close() {
        window.contentView = nil
        window.orderOut(nil)
    }

    private var contentHeight: CGFloat {
        window.contentView?.bounds.height ?? window.contentLayoutRect.height
    }

    private func click(_ point: NSPoint) {
        for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            let event = NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: index + 1,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            )
            if let event { window.sendEvent(event) }
        }
    }
}

/// A window that nobody sees, and that says it has the keyboard focus.
///
/// It has two pixels per point on every display. So the drawings are the same on every Mac.
private final class InvisibleWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
#elseif canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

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

    public init(_ rootView: Content, size: CGSize, colorScheme: ColorScheme = .light) {
        OneAtATimeTrait.requireTurn()
        hosting = UIHostingController(rootView: HostedRoot(content: rootView))
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        #if os(tvOS)
        // A page has no background there, and a button takes on the color of what is behind it.
        window.backgroundColor = colorScheme == .dark ? .black : .white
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

    /// What the window shows now.
    public func draw() -> Drawing? {
        layout()
        var isDrawn = false
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            isDrawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return isDrawn ? image.cgImage.flatMap(Drawing.init) : nil
    }

    public func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}
#endif
