import SwiftUI
import FyreBridge
#if os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#else
import UIKit
#endif

extension FyreClientProfile {
    /// What the app's front window looks like, for a tab that opens before a ``FyreView`` can tell.
    @MainActor
    static func current() -> FyreClientProfile {
        var profile = currentSystemDefault()
        profile.displayGamut = .current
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
    private static var frontWindow: UIWindow? { frontScene?.keyWindow ?? frontScene?.windows.first }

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

extension FyreDisplayGamut {
    /// The colors that the app's front window can show.
    @MainActor
    static var current: FyreDisplayGamut {
        #if os(macOS)
        let showsP3 = FyreClientProfile.frontWindow?.canRepresent(.p3) ?? NSScreen.main?.canRepresent(.p3)
        return showsP3 == false ? .srgb : .p3
        #elseif os(watchOS)
        // Every Apple Watch that runs watchOS 11 shows P3.
        return .p3
        #else
        return FyreDisplayGamut(FyreClientProfile.frontTraits)
        #endif
    }

    #if !os(macOS) && !os(watchOS)
    fileprivate init(_ traits: UITraitCollection) {
        self = traits.displayGamut == .SRGB ? .srgb : .p3
    }
    #endif
}

#if os(macOS)
/// An invisible view that says which colors its window can show. SwiftUI has no environment value for it.
struct FyreDisplayGamutReader: NSViewRepresentable {
    let onChange: @MainActor (FyreDisplayGamut) -> Void

    final class ReaderView: NSView {
        var onChange: (@MainActor (FyreDisplayGamut) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        @objc func windowChangedScreen(_ notification: Notification) {
            if notification.object as? NSWindow === window { report() }
        }

        private func report() {
            guard let window else { return }
            onChange?(window.canRepresent(.p3) ? .p3 : .srgb)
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
/// An invisible view that says which colors its window can show. SwiftUI has no environment value for it.
struct FyreDisplayGamutReader: UIViewRepresentable {
    let onChange: @MainActor (FyreDisplayGamut) -> Void

    final class ReaderView: UIView {
        var onChange: (@MainActor (FyreDisplayGamut) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        func report() {
            guard window != nil else { return }
            onChange?(FyreDisplayGamut(traitCollection))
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
