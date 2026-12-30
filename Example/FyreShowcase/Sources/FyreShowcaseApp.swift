import Foundation
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#endif
import FyreBridge
import FyreSwiftUI
import FyreShowcaseKit

#if os(watchOS)
/// Shared test-host view slot allowing `FyreShowcaseWatchTests` to mount live SwiftUI
/// views (`ShowcaseRootView`, `FyreView`) inside the real watchOS `WindowGroup` scene.
@Observable
@MainActor
final class FyreWatchTestHostSlot {
    static let shared = FyreWatchTestHostSlot()
    var viewID: UUID = UUID()
    var hostedView: AnyView?

    func mount<V: View>(_ view: V) {
        viewID = UUID()
        hostedView = AnyView(view)
    }

    func unmount() {
        hostedView = nil
        viewID = UUID()
    }
}
#endif

/// Multiplatform Slate Fyre SwiftUI Showcase application (iPhone, iPad, Mac, Vision Pro, Apple TV, Apple Watch).
///
/// Renders Northlight Pictures' Slate app purely from VML and VSS — including RFC 9110
/// `Accept: text/swiftui+vml` content negotiation, visionOS volumetric stage windows, and
/// ImmersiveSpace scenes — through `FyreEngine` and `LocalVMLMockHost` without requiring a live server.
@main
struct FyreShowcaseApp: App {
    /// Avoid booting a redundant background `ShowcaseController` when Xcode launches
    /// this app solely as the `TEST_HOST` for `FyreShowcaseTests` / `FyreShowcaseWatchTests`.
    private static var isRunningUnitTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    #if os(macOS)
    /// The tests open and close windows of their own, so the app that hosts them does not end with the last one.
    private final class Delegate: ShowcaseAppDelegate {
        override func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
            FyreShowcaseApp.isRunningUnitTests ? false : super.applicationShouldTerminateAfterLastWindowClosed(app)
        }
    }

    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    #endif

    var body: some Scene {
        WindowGroup("Slate — Fyre Showcase") {
            if Self.isRunningUnitTests {
                #if os(watchOS)
                if let hosted = FyreWatchTestHostSlot.shared.hostedView {
                    hosted.id(FyreWatchTestHostSlot.shared.viewID)
                } else {
                    Color.clear
                }
                #else
                Color.clear
                #endif
            } else if ProcessInfo.processInfo.arguments.contains(PictureView.launchArgument) {
                PictureView()
            } else {
                #if os(iOS)
                if ProcessInfo.processInfo.arguments.contains(ZoomTestView.launchArgument) {
                    ZoomTestView()
                } else if ProcessInfo.processInfo.arguments.contains(StackTestView.launchArgument) {
                    StackTestView()
                } else if ProcessInfo.processInfo.arguments.contains(FileTestView.launchArgument) {
                    FileTestView()
                } else if ProcessInfo.processInfo.arguments.contains(PhotoTestView.launchArgument) {
                    PhotoTestView()
                } else if ProcessInfo.processInfo.arguments.contains(PasteTestView.launchArgument) {
                    PasteTestView()
                } else if ProcessInfo.processInfo.arguments.contains(LeavingTestView.launchArgument) {
                    LeavingTestView()
                } else if ProcessInfo.processInfo.arguments.contains(FormsTestView.launchArgument) {
                    FormsTestView()
                } else if ProcessInfo.processInfo.arguments.contains(NavigationTestView.launchArgument) {
                    NavigationTestView()
                } else if ProcessInfo.processInfo.arguments.contains(ControlsTestView.launchArgument) {
                    ControlsTestView()
                } else {
                    ShowcaseRootView()
                }
                #else
                ShowcaseRootView()
                    #if os(macOS)
                    .frame(minWidth: 960, minHeight: 640)
                    #elseif os(visionOS)
                    .environment(\.fyreSpatialMode, .window)
                    #endif
                #endif
            }
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        // The system can take its time to open the window, and then it comes in the middle of a test.
        .defaultLaunchBehavior(Self.isRunningUnitTests ? .suppressed : .automatic)
        .commands { ShowcaseCommands() }
        #endif

        #if os(visionOS)
        WindowGroup("Slate Stage Volume", id: "fyre-volume") {
            VisionVolumeShowcaseView()
        }
        .windowStyle(.volumetric)
        .defaultSize(width: 0.65, height: 0.55, depth: 0.55, in: .meters)

        ImmersiveSpace(id: "fyre-immersive") {
            VisionImmersiveShowcaseView()
        }
        #endif
    }
}
