import Foundation
import FyreBridge

/// What brings a tab back after a restart, as in a browser (client-spec 4.4).
struct FyreSavedTab: Codable {
    /// What only the engine can read: the history with what was typed, and with the places of the scroll views.
    var history: Data
    var stacks: NavigationCoordinator.Saved
}

extension FyreTabSession {
    /// `nil` if the tab has no page yet, or if there is no room for it. `size` says how many bytes it needs together with everything that is
    /// saved with it.
    func savedTab(maxBytes: Int, size: (FyreSavedTab) -> Int?) -> FyreSavedTab? {
        guard var tab = navigation.saved.map({ FyreSavedTab(history: Data(), stacks: $0) }) else { return nil }
        // Without its pages, the best history of the engine would be of no use, and the other way round.
        while size(tab).map({ $0 > maxBytes / 2 }) != false {
            guard tab.stacks.dropOldPages() else { return nil }
        }
        // A list that still moves has not said yet which row comes first.
        for case let (list, _, row?) in scrolledContainers where list.firstRow == nil { geometry.updateFirstRow(of: list.id, to: row.id) }
        // As a text, three bytes need four.
        tab.history = engine.host.saveTab(tabID: id, maxBytes: (maxBytes - (size(tab) ?? maxBytes)) / 4 * 3 - 4)
        return tab.history.isEmpty ? nil : tab
    }

    /// Shows the pages of a saved tab again. Only the one in front loads now, and every other one when the user goes there. If the engine
    /// cannot read what it has saved, the tab opens `url` instead.
    func restore(_ tab: FyreSavedTab, orOpen url: URL) {
        guard !isInvalidated, let first = navigation.restore(tab.stacks) else { return navigate(to: url) }
        restoredKey = first.entryKey
        forgetPage(for: first.url)
        let host = engine.host
        let tabID = id
        enqueueOutbound { [weak self] in
            guard await !host.restoreTab(tabID: tabID, saved: tab.history, entryKey: first.entryKey) else { return }
            await self?.cannotRestore(orOpen: url)
        }
    }

    private func cannotRestore(orOpen url: URL) {
        restoredKey = nil
        navigation.reset()
        navigate(to: url)
    }
}
