import SwiftUI
import FyreBridge

/// Shows the pages of sheets and covers in front of a `FyreView`.
struct FyreModalPresenter: ViewModifier {
    let session: FyreTabSession
    /// What the view shows in a stack of the app. There, only the one in front can show a sheet.
    let item: FyreStackItem?

    @Environment(\.fyreNamespace) private var fyreNamespace
    @State private var opened = OpenedPages()

    private final class OpenedPages {
        var openings: [NavigationCoordinator.StackEntry.ID: FyreAlerts.Opening] = [:]
        /// Whether the view has not appeared yet. The page can then bring an alert in the same step.
        var isNew = true
    }

    private var navigation: NavigationCoordinator { session.navigation }

    func body(content: Content) -> some View {
        content
            .sheet(item: sheet, onDismiss: session.removeClosedDialogHosts) { entry in
                modal(entry, isTop: navigation.activeFullScreenCover == nil, zOrder: 1_800_000_000) {
                    navigation.activeSheet?.id == entry.id
                }
                .modifier(Cover(entry: cover(isOnSheet: true), onDismiss: session.removeClosedDialogHosts) { entry in
                    coverContent(entry, zOrder: 1_950_000_000)
                })
            }
            .modifier(Cover(entry: cover(isOnSheet: false), onDismiss: session.removeClosedDialogHosts) { entry in
                coverContent(entry, zOrder: 1_800_000_000)
            })
            .onAppear { opened.isNew = false }
    }

    private var sheet: Binding<NavigationCoordinator.StackEntry?> {
        Binding(
            get: { session.showsModals(item) ? unlessAlertOpens(navigation.activeSheet) : nil },
            set: { if session.showsModals(item) { navigation.activeSheet = $0 } }
        )
    }

    /// The system shows no cover next to a sheet, only on top of it.
    private func cover(isOnSheet: Bool) -> Binding<NavigationCoordinator.StackEntry?> {
        func isHere() -> Bool { session.showsModals(item) && (navigation.activeSheet != nil) == isOnSheet }
        return Binding(
            get: { isHere() ? unlessAlertOpens(navigation.activeFullScreenCover) : nil },
            set: { if isHere() { navigation.activeFullScreenCover = $0 } }
        )
    }

    /// While an alert opens, no other page can, see ``FyreAlerts``.
    private func unlessAlertOpens(_ entry: NavigationCoordinator.StackEntry?) -> NavigationCoordinator.StackEntry? {
        let open = [navigation.activeSheet?.id, navigation.activeFullScreenCover?.id]
        opened.openings = opened.openings.filter { open.contains($0.key) }
        guard let entry else { return nil }
        let opening = opened.openings[entry.id] ?? FyreAlerts.Opening()
        opened.openings[entry.id] = opening
        return session.alerts.allows(opening, as: .modal, isSecond: opened.isNew || session.alerts.isOneWanted) ? entry : nil
    }

    private func coverContent(_ entry: NavigationCoordinator.StackEntry, zOrder: Int) -> some View {
        modal(entry, isTop: true, zOrder: zOrder) { navigation.activeFullScreenCover?.id == entry.id }
    }

    /// `isOpen` asks the coordinator: a `Binding` still has its old value while SwiftUI builds a view.
    private func modal(
        _ entry: NavigationCoordinator.StackEntry, isTop: Bool, zOrder: Int, isOpen: @escaping () -> Bool
    ) -> some View {
        FyreNavigationModalContentView(session: session, entry: entry, isTop: isTop)
            .fyreSessionEnvironment(session, namespace: fyreNamespace)
            .environment(\.fyreZOrder, zOrder)
            .modifier(FyreDialogPresenter(session: session, isOpen: isOpen))
            .holdsSheet(isHeld(entry)) {
                if entry == navigation.activeFullScreenCover {
                    navigation.activeFullScreenCover = nil
                } else {
                    navigation.activeSheet = nil
                }
            }
    }

    private func isHeld(_ entry: NavigationCoordinator.StackEntry) -> Bool {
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
