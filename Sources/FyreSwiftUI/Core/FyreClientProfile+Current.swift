import SwiftUI
import FyreBridge
#if os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#else
import UIKit
#endif

extension FyreTargetPlatform {
    /// The system that the app runs on, and its version, such as `macOS 27.3`.
    static var runningSystem: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(FyreClientProfile.detectedTargetPlatform().displayName) \(version.majorVersion).\(version.minorVersion)"
    }
}

extension FyreClientProfile {
    /// What the app's front window looks like, for a tab that opens before a ``FyreView`` can tell.
    @MainActor
    static func current() -> FyreClientProfile {
        var profile = currentSystemDefault()
        profile.displayGamut = FyreDisplay.current.gamut
        #if os(macOS)
        let app: NSApplication? = NSApp
        let window = frontWindow
        if let appearance = window?.effectiveAppearance ?? app?.effectiveAppearance {
            profile.colorScheme = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        }
        if let app {
            profile.layoutDirection = app.userInterfaceLayoutDirection == .rightToLeft ? .rtl : .ltr
        }
        if let size = window?.contentLayoutRect.size {
            profile.orientation = size.width >= size.height ? .landscape : .portrait
        }
        if let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor {
            profile.displayScale = scale
        }
        let workspace = NSWorkspace.shared
        profile.contrast = workspace.accessibilityDisplayShouldIncreaseContrast ? .increased : .standard
        profile.reducedMotion = workspace.accessibilityDisplayShouldReduceMotion
        profile.reducedTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        #elseif os(watchOS)
        let device = WKInterfaceDevice.current()
        profile.colorScheme = .dark
        profile.displayScale = device.screenScale
        profile.reducedMotion = WKAccessibilityIsReduceMotionEnabled()
        profile.layoutDirection = device.layoutDirection == .rightToLeft ? .rtl : .ltr
        let sizes = ["XS", "S", "M", "L", "XL", "XXL", "XXXL"]
            + ["AccessibilityM", "AccessibilityL", "AccessibilityXL", "AccessibilityXXL", "AccessibilityXXXL"]
        if let index = sizes.firstIndex(where: { device.preferredContentSizeCategory == "UICTContentSizeCategory\($0)" }) {
            profile.dynamicType = dynamicTypeName(for: DynamicTypeSize.allCases[index])
        }
        #else
        let window = frontWindow
        let traits = frontTraits
        profile.colorScheme = traits.userInterfaceStyle == .dark ? .dark : .light
        profile.contrast = traits.accessibilityContrast == .high ? .increased : .standard
        profile.boldText = traits.legibilityWeight == .bold
        profile.layoutDirection = traits.layoutDirection == .rightToLeft ? .rtl : .ltr
        profile.reducedMotion = UIAccessibility.isReduceMotionEnabled
        profile.reducedTransparency = UIAccessibility.isReduceTransparencyEnabled
        if let size = DynamicTypeSize(traits.preferredContentSizeCategory) {
            profile.dynamicType = dynamicTypeName(for: size)
        }
        if let size = window?.bounds.size {
            profile.orientation = size.width >= size.height ? .landscape : .portrait
        }
        if traits.displayScale > 0 {
            profile.displayScale = traits.displayScale
        }
        if traits.horizontalSizeClass != .unspecified {
            profile.horizontalSizeClass = traits.horizontalSizeClass == .compact ? .compact : .regular
        }
        if traits.verticalSizeClass != .unspecified {
            profile.verticalSizeClass = traits.verticalSizeClass == .compact ? .compact : .regular
        }
        #endif
        return profile
    }

    #if os(macOS)
    @MainActor
    fileprivate static var frontWindow: NSWindow? {
        // Without an app, as in a command line tool, there is no `NSApp`.
        let app: NSApplication? = NSApp
        return app?.keyWindow ?? app?.mainWindow ?? app?.windows.first(where: \.isVisible)
    }
    #elseif !os(watchOS)
    @MainActor
    private static var frontScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    @MainActor
    fileprivate static var frontWindow: UIWindow? { frontScene?.keyWindow ?? frontScene?.windows.first }

    @MainActor
    fileprivate static var frontTraits: UITraitCollection {
        frontWindow?.traitCollection ?? frontScene?.traitCollection ?? .current
    }
    #endif

    static func dynamicTypeName(for size: DynamicTypeSize) -> String {
        switch size {
        case .xSmall: return "xSmall"
        case .small: return "small"
        case .medium: return "medium"
        case .large: return "large"
        case .xLarge: return "xLarge"
        case .xxLarge: return "xxLarge"
        case .xxxLarge: return "xxxLarge"
        case .accessibility1: return "accessibility1"
        case .accessibility2: return "accessibility2"
        case .accessibility3: return "accessibility3"
        case .accessibility4: return "accessibility4"
        case .accessibility5: return "accessibility5"
        @unknown default: return "large"
        }
    }
}

/// What the screen of a window can show.
struct FyreDisplay: Equatable {
    // Every Apple Watch that we support shows P3.
    var gamut = FyreDisplayGamut.p3
    var refreshRateHz = 60.0

    /// The screen of the app's front window.
    @MainActor
    static var current: FyreDisplay {
        #if os(watchOS)
        FyreDisplay()
        #elseif os(macOS)
        FyreDisplay(of: FyreClientProfile.frontWindow)
        #else
        FyreDisplay(of: FyreClientProfile.frontWindow, traits: FyreClientProfile.frontTraits)
        #endif
    }
}

#if os(macOS)
extension FyreDisplay {
    @MainActor
    fileprivate init(of window: NSWindow?) {
        gamut = (window?.canRepresent(.p3) ?? NSScreen.main?.canRepresent(.p3)) == false ? .srgb : .p3
        if let rate = (window?.screen ?? .main)?.maximumFramesPerSecond, rate > 0 { refreshRateHz = Double(rate) }
    }
}

/// An invisible view that says what the screen of its window can show. SwiftUI has no environment value for it.
struct FyreDisplayReader: NSViewRepresentable {
    let onChange: @MainActor (FyreDisplay) -> Void

    final class ReaderView: NSView {
        var onChange: (@MainActor (FyreDisplay) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        @objc func windowChangedScreen(_ notification: Notification) {
            if notification.object as? NSWindow === window { report() }
        }

        private func report() {
            guard let window else { return }
            onChange?(FyreDisplay(of: window))
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        NotificationCenter.default.addObserver(
            view,
            selector: #selector(ReaderView.windowChangedScreen),
            name: NSWindow.didChangeScreenNotification,
            object: nil
        )
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}
}
#elseif !os(watchOS)
extension FyreDisplay {
    @MainActor
    fileprivate init(of window: UIWindow?, traits: UITraitCollection) {
        gamut = traits.displayGamut == .SRGB ? .srgb : .p3
        #if os(visionOS)
        refreshRateHz = 90
        #else
        if let rate = window?.windowScene?.screen.maximumFramesPerSecond, rate > 0 { refreshRateHz = Double(rate) }
        #endif
    }
}

/// An invisible view that says what the screen of its window can show. SwiftUI has no environment value for it.
struct FyreDisplayReader: UIViewRepresentable {
    let onChange: @MainActor (FyreDisplay) -> Void

    final class ReaderView: UIView {
        var onChange: (@MainActor (FyreDisplay) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        /// UIKit does not tell when a window moves to another screen. It mostly changes its size there.
        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        func report() {
            guard let window else { return }
            onChange?(FyreDisplay(of: window, traits: traitCollection))
        }
    }

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        view.registerForTraitChanges([UITraitDisplayGamut.self]) { (view: ReaderView, _: UITraitCollection) in
            view.report()
        }
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {}
}
#endif

#if os(iOS) || os(tvOS)
/// An invisible view that says when the user changes between light and dark in the system. What a page asks for with
/// `preferredColorScheme` only changes its window, and not its scene.
struct FyreSystemColorSchemeReader: UIViewRepresentable {
    let onChange: @MainActor (ColorScheme) -> Void

    final class ReaderView: UIView {
        var onChange: (@MainActor (ColorScheme) -> Void)?
        private var observed: (scene: UIWindowScene, registration: any UITraitChangeRegistration)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let observed { observed.scene.unregisterForTraitChanges(observed.registration) }
            observed = window?.windowScene.map { scene in
                let registration = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
                    self?.onChange?(scene.traitCollection.userInterfaceStyle == .dark ? .dark : .light)
                }
                return (scene, registration)
            }
        }
    }

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }
}
#endif

extension CGRect {
    /// How much of the height of a page is under the keyboard.
    func height(under keyboard: CGRect) -> Double {
        let covered = intersection(keyboard).height
        return covered.isFinite ? covered : 0
    }
}

#if os(iOS)
/// An invisible view behind a whole page that says how much of it is under the keyboard.
struct FyreKeyboardReader: UIViewRepresentable {
    @Binding var height: Double

    final class ReaderView: UIView {
        var onChange: (@MainActor (Double) -> Void)?
        /// Where the keyboard is on its screen.
        private var keyboard: (frame: CGRect, screen: UIScreen)?

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        @objc func keyboardMoves(_ notification: Notification) {
            guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  let screen = notification.object as? UIScreen else { return }
            keyboard = (frame, screen)
            report()
        }

        @objc func keyboardHides() {
            keyboard = nil
            report()
        }

        private func report() {
            guard let keyboard, window?.windowScene?.screen === keyboard.screen else {
                onChange?(0)
                return
            }
            onChange?(bounds.height(under: convert(keyboard.frame, from: keyboard.screen.coordinateSpace)))
        }
    }

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.onChange = { if height != $0 { height = $0 } }
        let center = NotificationCenter.default
        center.addObserver(
            view, selector: #selector(ReaderView.keyboardMoves),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        center.addObserver(
            view, selector: #selector(ReaderView.keyboardHides),
            name: UIResponder.keyboardWillHideNotification, object: nil
        )
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {}
}
#endif
