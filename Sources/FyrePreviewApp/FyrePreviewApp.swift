import SwiftUI
#if os(macOS)
import AppKit
#endif
import FyreShowcaseKit

#if os(macOS)
private final class FyrePreviewAppDelegate: ShowcaseAppDelegate {
    @objc func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    @objc func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}

/// Brings the SwiftUI `WindowGroup` window to the front deterministically once AppKit
/// attaches it to the view hierarchy, avoiding any startup race against `applicationDidFinishLaunching`.
private struct WindowActivationAnchor: NSViewRepresentable {
    final class AnchorView: NSView {
        private var hasActivatedWindow = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !hasActivatedWindow, let window else { return }
            hasActivatedWindow = true
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func makeNSView(context: Context) -> AnchorView {
        AnchorView()
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {}
}
#endif

/// SwiftPM command-line entry point (`swift run FyrePreviewApp`) hosting the
/// Slate multiplatform Fyre SwiftUI Showcase.
///
/// Supports `--route /path`, `--route=/path`, `--theme system|editorial|cinema`, and
/// `--theme=...` launch arguments. For a full `.app` bundle or iOS/tvOS/watchOS/visionOS
/// Simulator launches, use `./scripts/run-showcase.sh`.
@main
struct FyrePreviewApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(FyrePreviewAppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup("Slate — Fyre Showcase") {
            ShowcaseRootView()
                #if os(macOS)
                .frame(minWidth: 960, minHeight: 640)
                .background(WindowActivationAnchor().frame(width: 0, height: 0))
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        .commands { ShowcaseCommands() }
        #endif
    }
}
