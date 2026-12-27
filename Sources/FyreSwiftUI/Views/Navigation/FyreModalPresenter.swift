import SwiftUI
import FyreBridge

/// Shows the pages of sheets and covers in front of a `FyreView`. Each of them presents the next one itself, as in SwiftUI.
struct FyreModalPresenter: ViewModifier {
    let session: FyreTabSession
    /// What the view shows in a stack of the app. There, only the one in front can show a sheet.
    let item: FyreStackItem?
    /// The sheet or cover whose page this belongs to, and what has opened it. Nothing for the page below all of them.
    var below: (entry: NavigationCoordinator.StackEntry, opener: OpenedPage)?
    /// How many sheets and covers are below the one that this presents.
    var position = 0

    @Environment(\.fyreNamespace) private var fyreNamespace
    @State private var opened = OpenedPage()

    final class OpenedPage {
        var opening: (id: NavigationCoordinator.StackEntry.ID, FyreAlerts.Opening)?
        /// Whether the view has not appeared yet. The page can then bring an alert in the same step.
        var isNew = true
        /// The same for the page of the sheet that this one shows now.
        weak var next: OpenedPage?
        /// Whether what has opened this page knows of it.
        var isKnown = false
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: modal(isCover: false), onDismiss: session.removeClosedDialogHosts) { page(of: $0) }
            .modifier(Cover(entry: modal(isCover: true), onDismiss: session.removeClosedDialogHosts) { page(of: $0) })
            .onAppear {
                opened.isNew = false
                below?.opener.next = opened
            }
    }

    private var entry: NavigationCoordinator.StackEntry? {
        let isInOpenSheet = isInOpenSheet, shown = session.shownModals
        let next = below.map { below in shown.drop { $0 != below.entry }.dropFirst().first } ?? shown.first
        guard let next, isInOpenSheet, session.showsModals(item) else {
            opened.next = nil
            return nil
        }
        return next
    }

    /// On a Mac, the views of a sheet that has closed stay for good. SwiftUI still updates them, and does not tell them that they are gone. They
    /// must not show the next page a second time, in a window that nobody sees.
    private var isInOpenSheet: Bool {
        guard let opener = below?.opener else { return true }
        if !opened.isKnown { (opened.isKnown, opener.next) = (true, opened) }
        return opener.next === opened
    }

    private func modal(isCover: Bool) -> Binding<NavigationCoordinator.StackEntry?> {
        func shown() -> NavigationCoordinator.StackEntry? { entry.flatMap { ($0.presentationHint == .fullScreenCover) == isCover ? $0 : nil } }
        return Binding(get: { shown().flatMap(unlessAlertOpens) }, set: { if $0 == nil { shown().map(session.close) } })
    }

    /// While an alert opens, no other page can, see ``FyreAlerts``.
    private func unlessAlertOpens(_ entry: NavigationCoordinator.StackEntry) -> NavigationCoordinator.StackEntry? {
        let opening = opened.opening.flatMap { $0.id == entry.id ? $0.1 : nil } ?? FyreAlerts.Opening()
        opened.opening = (entry.id, opening)
        return session.alerts.allows(opening, as: .modal, isSecond: opened.isNew || session.alerts.isOneWanted) ? entry : nil
    }

    private func page(of entry: NavigationCoordinator.StackEntry) -> some View {
        let isTop = entry == session.shownModals.last
        return FyreNavigationModalContentView(session: session, entry: entry, isTop: isTop)
            .fyreSessionEnvironment(session, namespace: fyreNamespace)
            .environment(\.fyreZOrder, 1_800_000_000 + 20_000_000 * min(position, 16))
            // It asks the session: a `Binding` still has its old value while SwiftUI builds a view.
            .modifier(FyreDialogPresenter(session: session, isCovered: !isTop, isOpen: { session.shownModals.contains(entry) }))
            .holdsSheet(isHeld(entry)) { session.close(entry) }
            .modifier(FyreModalPresenter(session: session, item: item, below: (entry, opened), position: position + 1))
    }

    private func isHeld(_ entry: NavigationCoordinator.StackEntry) -> Bool {
        let navigation = session.navigation
        guard entry != navigation.nextScreen?.entry else { return false }
        #if os(tvOS)
        // The same button also goes back in a stack on the sheet.
        guard navigation.frontEntry(of: entry) == entry else { return false }
        #endif
        return navigation.canAsk(beforeLeaving: entry)
    }
}

/// A full-screen cover. macOS has none, and shows a sheet instead.
private struct Cover<CoverContent: View>: ViewModifier {
    @Binding var entry: NavigationCoordinator.StackEntry?
    let onDismiss: () -> Void
    @ViewBuilder let cover: (NavigationCoordinator.StackEntry) -> CoverContent

    func body(content: Content) -> some View {
        #if os(macOS)
        // Of two sheets on the same view, only one works.
        content.background { SwiftUI.Color.clear.sheet(item: $entry, onDismiss: onDismiss, content: cover) }
        #else
        content.fullScreenCover(item: $entry, onDismiss: onDismiss, content: cover)
        #endif
    }
}
