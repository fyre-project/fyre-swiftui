import SwiftUI
import FyreBridge

/// Closes what the app has around a tab, such as a sheet. The first `FyreView` of the tab owns this, and not the tab: `dismiss` can
/// hold on to whatever holds the tab, and then nobody would ever free them.
@MainActor
final class FyreWayOut {
    var dismiss: () -> Void = {}
}

/// Lets the pages of a tab ask before what is around the tab goes away with it: its window, a sheet of the app, or a page in a
/// stack of the app.
struct FyreSurroundings: ViewModifier {
    let session: FyreTabSession
    /// The later page that this `FyreView` shows in a stack of the app. `nil` stands for the first page, and for the whole tab.
    let item: FyreStackItem?

    @State private var wayOut = FyreWayOut()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    #if os(macOS)
    @State private var isOnSheet = false
    #elseif os(iOS) || os(visionOS)
    @Environment(\.dismissWindow) private var dismissWindow
    #endif

    func body(content: Content) -> some View {
        let canAsk = session.leaving.canAsk
        let _ = rememberDismiss()
        content
            .holdsPage(canAsk && item == nil && isWayOut, of: session, goBack: askAndClose)
            #if os(iOS)
            .holdsSheet(canAsk, close: askAndClose)
            .modifier(AsksBeforeWindowCloses(session: session, canAsk: canAsk && session.itemInFront == item))
            #elseif os(macOS)
            .background { WindowHolder(session: session, canAsk: canAsk, isOnSheet: $isOnSheet, closeSheet: askAndClose) }
            // Without this, some key could still close the sheet, and nobody would be asked.
            .background { if isOnSheet { SwiftUI.Color.clear.interactiveDismissDisabled() } }
            #endif
            .onEveryChange(of: session.isOver, initial: true) {
                if item == nil, session.isOver { close() }
            }
    }

    /// Whether "back" leads out of the tab. On the first page of the whole app, the remote of an Apple TV leads to the Home screen, and
    /// nobody loses anything.
    private var isWayOut: Bool {
        #if os(macOS) || os(watchOS)
        // A sheet has no back button that another one could stand in for.
        guard session.placeInApp == .stack else { return false }
        #endif
        return isPresented && session.isOnFirstPage
    }

    /// On a later page, `dismiss` only leads back to the page before.
    private func rememberDismiss() {
        guard item == nil else { return }
        wayOut.dismiss = { [dismiss] in dismiss() }
        session.leaving.wayOut = wayOut
    }

    private func askAndClose() {
        Task {
            if await session.engine.closeTab(session, promptUnload: true) { session.leaving.wayOut?.dismiss() }
        }
    }

    private func close() {
        #if os(macOS)
        // In a window that AppKit has opened, SwiftUI has nothing to dismiss.
        if !isPresented, let window = session.window { return window.close() }
        #elseif os(iOS) || os(visionOS)
        if !isPresented { return dismissWindow() }
        #endif
        dismiss()
    }
}

#if os(iOS)
/// An iPad asks by itself before it closes a window, and the app can only tell it beforehand to do so. No page is asked then.
private struct AsksBeforeWindowCloses: ViewModifier {
    let session: FyreTabSession
    let canAsk: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            content.dismissalConfirmationDialog(
                word(.ofClient("Leave this page?")), shouldPresent: canAsk && session.dismissalDialogs.isEmpty
            ) {
                SwiftUI.Button(word(.ofClient("Leave")), role: .destructive) {}
                SwiftUI.Button(word(.ofClient("Stay")), role: .cancel) {}
            } message: {
                SwiftUI.Text(verbatim: word(.ofClient("Changes may be lost, and uploads may stop.")))
            }
        } else {
            content
        }
    }

    private func word(_ resource: LocalizedStringResource) -> String { String(resource, in: session.appLocale) }
}
#endif
