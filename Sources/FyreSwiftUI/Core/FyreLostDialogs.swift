#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// Brings a dialog back that SwiftUI has lost. Otherwise its script would wait for ever, and nobody could use the page any more.
///
/// SwiftUI does not say that it has lost something, but UIKit knows what is on the screen. If the page, or what it has opened, is in front there
/// without the dialog for too long, that is lost, and perhaps also something else that the page has opened. So it comes once more, on what the
/// user really sees.
struct FindsLostDialogs: ViewModifier {
    let session: FyreTabSession
    let host: FyreDialogHost
    /// Whether this is the page. One of them is enough to look.
    let isPage: Bool

    /// A dialog is there after one second, also if it has to wait until a sheet is open. A busy device can need three times as long.
    private static let patience = 3.0
    private static let looksPerSecond = 4.0

    func body(content: Content) -> some View {
        content
            .background { Finder(host: host) }
            .task(every: isPage ? session.activeDialog?.id : nil) { if isPage { await follow() } }
    }

    private func follow() async {
        // It counts how often it has looked, and not the time, because that also goes on while the system has stopped the app.
        var looks = 0.0
        while session.activeDialog != nil, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1 / Self.looksPerSecond))
            let place = placeWithoutDialog
            looks = place == nil ? 0 : looks + 1
            guard let place, looks == Self.patience * Self.looksPerSecond else { continue }
            looks = 0
            FyreDiagnostics.emit(
                code: .view003, message: "A dialog of the page did not get onto the screen, so it opens once more.",
                hint: "This is a mistake of the client or of the system. Please report it, with what the page has opened just before.", session: session
            )
            await session.openDialogAgain(on: place)
        }
    }

    /// The page, or what it has opened, if that is in front and nothing moves. `nil` if a dialog is there, or something of the app, and also while
    /// the system has a dialog of its own in front, because the app is not active then.
    private var placeWithoutDialog: FyreDialogHost? {
        guard let window = host.view?.window, window.windowScene?.activationState == .foregroundActive, let root = window.rootViewController else { return nil }
        let controllers = session.controllers(from: root)
        // On a Vision Pro, what a tab has opened can be next to an alert, and not in front of it.
        let hasAlert = controllers.contains { $0 is UIAlertController && $0.presentedViewController == nil }
        guard let front = controllers.last, !hasAlert, !controllers.contains(where: { $0.isBeingPresented || $0.isBeingDismissed }) else { return nil }
        return session.dialogHosts.last { $0.view?.isDescendant(of: front.view) == true }
    }

    private struct Finder: UIViewRepresentable {
        let host: FyreDialogHost

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: UIView, context: Context) { host.view = view }
    }
}
#endif
