#if os(macOS)
import AppKit
import SwiftUI
import FyreBridge

/// Holds the window or the sheet of the app around it while a page of the tab can ask.
struct WindowHolder: NSViewRepresentable {
    let session: FyreTabSession
    let canAsk: Bool
    /// Whether it is on a sheet and holds that.
    @Binding var isOnSheet: Bool
    let closeSheet: () -> Void

    func makeNSView(context: Context) -> HolderView { HolderView() }

    func updateNSView(_ view: HolderView, context: Context) {
        view.session = session
        view.report = { if isOnSheet != $0 { isOnSheet = $0 } }
        view.closeSheet = closeSheet
        view.canAsk = canAsk
    }

    final class HolderView: NSView {
        weak var session: FyreTabSession?
        var report: (_ isOnSheet: Bool) -> Void = { _ in }
        var closeSheet: () -> Void = {}
        var canAsk = false {
            didSet { if canAsk != oldValue { update(in: window) } }
        }
        private var escape: Any?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            update(in: newWindow)
        }

        private func update(in window: NSWindow?) {
            holdSheet(canAsk ? window : nil)
            // A window only becomes a sheet when its content is there.
            Task { [weak self, weak window] in
                if let self { report(canAsk && window?.isSheet == true) }
            }
            // Behind another tab of the app, the view is in no window. The page still goes with the last one.
            guard window != nil else { return }
            FyreWindowGuard.guards(self, in: canAsk ? window : nil)
        }

        /// Escape and Command-Period close a sheet. SwiftUI can only turn that off, so this asks the page instead.
        private func holdSheet(_ window: NSWindow?) {
            escape.map(NSEvent.removeMonitor)
            escape = nil
            guard window != nil else { return }
            escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
                let isPeriod = event.charactersIgnoringModifiers == "." && event.modifierFlags.contains(.command)
                guard let self, let window, window.isSheet, event.window === window, event.keyCode == 53 || isPeriod,
                      !KeyboardFocus.isComposing(in: session) else { return event }
                // SwiftUI lets the keys press a button for `cancelAction` on the sheet: on macOS 15 both, and later only Escape, while the
                // cursor is in no text. Otherwise they close the sheet.
                let isForButton = if #available(macOS 26, *) { !isPeriod && !(window.firstResponder is NSText) } else { true }
                if isForButton, KeyboardFocus.pressButton(for: "\u{1b}", keyCode: 53, in: window) { return nil }
                closeSheet()
                return nil
            }
        }
    }
}

/// Asks the pages in a window of a Mac before it closes, or before the app quits. It stands in front of the delegate that the
/// window has, but only while a page can ask.
///
/// SwiftUI has `dismissalConfirmationDialog` for this. But that cannot ask the page whether there is something to lose.
@MainActor
final class FyreWindowGuard: NSObject, NSWindowDelegate {
    private static let guards = NSMapTable<NSWindow, FyreWindowGuard>.weakToStrongObjects()

    private weak var window: NSWindow?
    private nonisolated(unsafe) weak var original: (any NSWindowDelegate)?
    private let sessions = NSHashTable<FyreTabSession>.weakObjects()
    /// The views in this window that have shown these tabs.
    private let holders = NSHashTable<WindowHolder.HolderView>.weakObjects()
    private var isAsking = false

    /// From now on, the pages of this tab are asked before this window closes, and before no other one.
    static func guards(_ holder: WindowHolder.HolderView, in window: NSWindow?) {
        guard let session = holder.session else { return }
        for other in guards.objectEnumerator()?.allObjects as? [FyreWindowGuard] ?? [] where other.window !== window {
            other.sessions.remove(session)
            if other.sessions.allObjects.isEmpty { other.leave() }
        }
        guard let window else { return }
        let current = guards.object(forKey: window) ?? FyreWindowGuard(window)
        current.sessions.add(session)
        current.holders.add(holder)
    }

    private init(_ window: NSWindow) {
        self.window = window
        original = window.delegate
        super.init()
        window.delegate = self
        Self.guards.setObject(self, forKey: window)
        Self.holdEndOfApp()
        ProcessInfo.processInfo.disableSuddenTermination()
    }

    deinit { ProcessInfo.processInfo.enableSuddenTermination() }

    private func leave() {
        guard let window else { return }
        if window.delegate === self { window.delegate = original }
        Self.guards.removeObject(forKey: window)
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard original?.windowShouldClose?(window) ?? true else { return false }
        if sessionsThatCanAsk.isEmpty { return true }
        Task {
            if await closeTabs() { window.close() }
        }
        return false
    }

    private var sessionsThatCanAsk: [FyreTabSession] { sessions.allObjects.filter(\.leaving.canAsk) }

    /// Closes the tabs in the window that can ask. Returns `false` if the user wants to stay.
    private func closeTabs() async -> Bool {
        guard let window, !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let sessions = sessionsThatCanAsk
        guard let first = sessions.first else { return true }
        let isShown = holders.allObjects.contains { $0.session === first && $0.window === window }
        if sessions.count == 1, isShown { return await first.engine.closeTab(first, promptUnload: true) }
        // A closed tab cannot come back when the user wants to stay at the next one. And nobody sees the question of a tab behind
        // another one of the app. So the window asks once for all of them.
        guard await ask(on: window, in: first.appLocale) else { return false }
        for session in sessions { await session.engine.endTab(session, promptUnload: true) }
        return true
    }

    private func ask(on window: NSWindow, in appLocale: Locale) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(.ofClient("Leave this page?"), in: appLocale)
        alert.informativeText = String(.ofClient("Changes may be lost, and uploads may stop."), in: appLocale)
        alert.addButton(withTitle: String(.ofClient("Leave"), in: appLocale)).hasDestructiveAction = true
        alert.addButton(withTitle: String(.ofClient("Stay"), in: appLocale)).keyEquivalent = "\u{1b}"
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    // MARK: - The End of the App

    private static var classesOfApp: Set<ObjectIdentifier> = []

    /// From now on, the app also asks the pages before it quits. Its delegate still decides first.
    ///
    /// This replaces the method of the delegate, and does not stand in front of it, because the code of an app often expects its own
    /// class in `NSApplication.shared.delegate`.
    private static func holdEndOfApp() {
        guard let delegate = NSApplication.shared.delegate, let type = object_getClass(delegate),
              classesOfApp.insert(ObjectIdentifier(type)).inserted else { return }
        typealias Decide = @convention(c) (AnyObject, Selector, NSApplication) -> UInt
        let selector = #selector(NSApplicationDelegate.applicationShouldTerminate(_:))
        let original = class_getInstanceMethod(type, selector).map {
            unsafeBitCast(method_getImplementation($0), to: Decide.self)
        }
        let decide: @convention(block) (AnyObject, NSApplication) -> UInt = { delegate, app in
            MainActor.assumeIsolated {
                let now = NSApplication.TerminateReply.terminateNow.rawValue
                if haveAllAgreed { return now }
                let answer = original?(delegate, selector, app) ?? now
                guard answer == now, openGuards.contains(where: { !$0.sessionsThatCanAsk.isEmpty }) else { return answer }
                return askBeforeEnd().rawValue
            }
        }
        class_replaceMethod(type, selector, imp_implementationWithBlock(decide), "Q@:@")
        // AppKit asks a delegate only once what it can do.
        NSApplication.shared.delegate = nil
        NSApplication.shared.delegate = delegate
    }

    /// Whether the delegate of the app and all pages have agreed.
    private static var haveAllAgreed = false

    /// Only a test changes this.
    static var quitApp: () -> Void = { NSApplication.shared.terminate(nil) }

    private static func askBeforeEnd() -> NSApplication.TerminateReply {
        // The system waits for the answer, for example before it logs the user out. An app that quits itself must not wait: if it
        // does that in a task, no other one runs until `terminate` has returned.
        let isSystemWaiting = NSAppleEventManager.shared().currentAppleEvent != nil
        Task {
            haveAllAgreed = await closeAllTabs()
            defer { haveAllAgreed = false }
            if isSystemWaiting {
                NSApplication.shared.reply(toApplicationShouldTerminate: haveAllAgreed)
            } else if haveAllAgreed {
                quitApp()
            }
        }
        return isSystemWaiting ? .terminateLater : .terminateCancel
    }

    private static var openGuards: [FyreWindowGuard] {
        // The app also lists windows that are closed. A hidden app shows none at all.
        let isHidden = NSApplication.shared.isHidden
        return NSApplication.shared.windows.filter { $0.isVisible || $0.isMiniaturized || isHidden }
            .compactMap { guards.object(forKey: $0) }
    }

    /// Asks in one window after the other, and stops when the user wants to stay.
    private static func closeAllTabs() async -> Bool {
        var closed: [NSWindow] = []
        for one in openGuards where !one.sessionsThatCanAsk.isEmpty {
            guard let window = one.window else { continue }
            if !window.isKeyWindow {
                // It can be behind others or in the Dock, and the app in the background.
                NSApplication.shared.activate()
                window.deminiaturize(nil)
                window.makeKeyAndOrderFront(nil)
            }
            guard await one.closeTabs() else {
                // The app goes on, but the pages in these windows are gone.
                for window in closed {
                    if let parent = window.sheetParent { parent.endSheet(window) } else { window.close() }
                }
                return false
            }
            closed.append(window)
        }
        return true
    }

    // The delegate before still hears of everything else.
    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { original }
}
#endif
