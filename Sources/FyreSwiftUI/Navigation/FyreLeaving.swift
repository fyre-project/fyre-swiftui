import FyreBridge

/// Lets a page ask before the user leaves it, for example about something that is not saved yet (client-spec 9.5).
///
/// The engine asks the page and decides whether the user is asked. It says beforehand which page can ask. While one can, the
/// client moves nothing by itself, but it waits only two seconds for an engine that says nothing.
@MainActor
final class FyreLeaving {
    private unowned let session: FyreTabSession
    /// Ends the wait for the engine.
    private var patience: Task<Void, Never>?
    /// Waits until the tab is closed or the user wants to stay.
    private var closing: CheckedContinuation<Bool, Never>?
    /// Where the user was on the page that they want to leave. If it stays, its views can be new.
    private var place: Place?
    private var endOfPlace: Task<Void, Never>?
    /// The control that had the focus until a finger moved the page.
    private var focusBeforeSwipe: FyreNodeID?
    weak var wayOut: FyreWayOut?

    private struct Place {
        let entryID: String
        let focusedNodeID: FyreNodeID?
        let scrolled: [(node: FyreNode, metrics: FyreScrollMetrics, row: FyreNode?)]
        /// Whether SwiftUI has taken the views away in which the user was there.
        var isLost = false
    }

    init(session: FyreTabSession) {
        self.session = session
    }

    private var navigation: NavigationCoordinator { session.navigation }

    /// Whether a page of the tab can ask before the tab closes.
    var canAsk: Bool { navigation.entryThatCanAsk != nil }

    /// Whether the user wants to close the tab.
    var isClosing: Bool { closing != nil }

    /// Whether the user has to answer a question of the engine. Until then, nothing else leads out of the page.
    private var isAsking: Bool { session.dialogs.contains(where: \.isFromEngine) }

    /// The user goes `steps` back in the history. If a page can ask, it is still there.
    func goBack(_ steps: Int) { take { session.goHistory(delta: -steps) } }

    /// The user goes to a page that a stack still shows.
    func go(to entry: NavigationCoordinator.StackEntry) { take { session.returnToEntry(entry) } }

    private func take(_ step: () -> Void) {
        // Before the engine has followed, a second step begins on a page that the user has not used.
        if place == nil || navigation.isHoldingStep {
            place = navigation.activeCommittedEntryKey.map {
                Place(
                    entryID: $0, focusedNodeID: session.pendingFocusNodeID ?? focusBeforeSwipe,
                    scrolled: FyreRestorableSessionState.scrolledContainers(in: session)
                )
            }
        }
        // The newest wish counts.
        if !isAsking { endClosing(false) }
        step()
        if navigation.isHoldingStep {
            waitForEngine()
            pageStays()
        }
    }

    /// Asks the engine whether the tab can close, although a page can ask. Returns `false` if the user wants to stay.
    func canClose() async -> Bool {
        guard closing == nil, !isAsking else { return false }
        session.requestClosing()
        return await withCheckedContinuation {
            closing = $0
            waitForEngine()
        }
    }

    // MARK: - What the Engine Says

    /// The user decides now, however long that takes.
    func questionHasCome(_ request: FyreDialogRequest) {
        guard request.isFromEngine else { return }
        patience?.cancel()
        guard request.kind == .leavePage else { return }
        // The user can have left the page before the engine knew that it asks.
        navigation.bringBackPage()
        pageStays()
    }

    func questionIsAnswered(_ request: FyreDialogRequest, with response: FyreDialogResponse) {
        guard request.isFromEngine else { return }
        if response == .dismissed {
            navigation.dropHeldStep()
            endClosing(false)
        } else if isClosing || navigation.isHoldingStep {
            waitForEngine()
        }
    }

    /// The engine shows another page, or the one that stays.
    func engineHasMoved() {
        if !isClosing { patience?.cancel() }
        if place?.entryID != navigation.activeCommittedEntryKey { place = nil }
        pageStays()
    }

    // MARK: - A Page That Stays

    /// iOS takes the focus away as soon as a finger moves a page that zooms, on iOS 18 any page. If the user lets go early, it gives
    /// the focus back. So a page that stays gets it back, too.
    func focusHasMoved(from old: FyreNodeID?, to new: FyreNodeID?) {
        focusBeforeSwipe = new == nil && session.isPageAtFinger ? old : nil
    }

    /// SwiftUI builds the views of the page again right away, or never.
    private func pageStays() {
        guard place != nil else { return }
        endOfPlace?.cancel()
        endOfPlace = Task { [weak self, sleep = session.sleep] in
            await sleep(.seconds(2))
            if !Task.isCancelled { self?.place = nil }
        }
    }

    /// SwiftUI has built views of a page, or has taken some away. It can do the first before the second, and then the old ones must
    /// not take what is for the new ones.
    func viewsHaveChanged(of entryID: String, areGone: Bool) {
        guard place?.entryID == entryID else { return }
        if areGone { place?.isLost = true }
        guard let place, place.isLost, session.hasViews(of: entryID), entryID == navigation.topEntry?.id else { return }
        self.place = nil
        for (node, metrics, row) in place.scrolled {
            if let row {
                session.scroll(node, toRow: row)
            } else {
                session.scrollTo(containerNodeID: node.id, x: metrics.offsetX, y: metrics.offsetY)
            }
        }
        place.focusedNodeID.map(session.store.returnFocus)
    }

    // MARK: - The End

    func tabIsGone() {
        navigation.entryThatCanAsk = nil
        patience?.cancel()
        endOfPlace?.cancel()
        place = nil
        endClosing(true)
    }

    private func endClosing(_ isClosed: Bool) {
        closing?.resume(returning: isClosed)
        closing = nil
    }

    private func waitForEngine() {
        patience?.cancel()
        patience = Task { [weak self, sleep = session.sleep] in
            await sleep(.seconds(2))
            guard !Task.isCancelled, let self, !isAsking else { return }
            navigation.takeHeldStep()
            endClosing(true)
        }
    }
}

extension FyreDialogRequest {
    /// Whether the question is about what the user wants to do, and not from a script.
    fileprivate var isFromEngine: Bool { [.leavePage, .sendAgain].contains(kind) }

    /// What the client says when nobody sees the tab any more. The user has left its pages already.
    var answerWithoutUser: FyreDialogResponse { kind == .leavePage ? .accepted(text: nil) : .dismissed }
}
