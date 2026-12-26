#if os(macOS)
import AppKit
import SwiftUI

// What every app on a computer has (client-spec 10.5), for both showcase apps.

/// The showcase ends when its last window closes, after its engines have shut down.
@MainActor
open class ShowcaseAppDelegate: NSObject, NSApplicationDelegate {
    /// Only a test changes this.
    var quit: (NSApplication) -> Void = { $0.terminate(nil) }

    open func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        // The pages that can ask have been asked when the window closed.
        Task {
            await ShowcaseController.shutdownAll()
            quit(app)
        }
        return false
    }
}

/// The menu commands of the showcase, for the window in front.
public struct ShowcaseCommands: Commands {
    @FocusedValue(ShowcaseController.self) private var controller

    public init() {}

    public var body: some Commands {
        let session = controller?.activeSession
        CommandGroup(after: .toolbar) {
            Button("Reload") { controller?.reloadActiveRoute() }
                .keyboardShortcut("r")
                .disabled(session == nil)
            Button(controller?.showVMLInspector == true ? "Hide Source" : "Show Source") {
                controller?.showVMLInspector.toggle()
            }
            .keyboardShortcut("i")
            .disabled(controller == nil)
        }
        CommandMenu("History") {
            Button("Back") { session?.goBack() }
                .keyboardShortcut("[")
                .disabled(session?.canGoBack != true)
            Button("Forward") { session?.goForward() }
                .keyboardShortcut("]")
                .disabled(session == nil)
            Button("Home") {
                if let route = controller?.selectedRoute { session?.navigate(to: route.url) }
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(session == nil)
        }
    }
}
#endif
