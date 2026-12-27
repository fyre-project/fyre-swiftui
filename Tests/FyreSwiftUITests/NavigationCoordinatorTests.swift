import Foundation
import Observation
import Synchronization
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

private final class NavigationObservationSpy: Sendable {
    private struct State: Sendable {
        var fired: Bool = false
    }

    private let state = Mutex(State())

    var fired: Bool { state.withLock { $0.fired } }

    func markFired() {
        state.withLock { $0.fired = true }
    }
}

@Suite("NavigationCoordinator Tests", .oneAtATime)
@MainActor
struct NavigationCoordinatorTests {
    // MARK: - Helpers

    private func makeURL(_ path: String) throws -> URL {
        try #require(URL(string: "https://fyre.local\(path)"))
    }

    private func makeRootNode(id: FyreNodeID, label: String) -> FyreNode {
        FyreNode(
            id: id,
            kind: .document,
            children: [
                FyreNode(
                    id: id + 1,
                    kind: .element,
                    tagName: "Text",
                    children: [
                        FyreNode(id: id + 2, kind: .text, textValue: label),
                    ]
                ),
            ]
        )
    }

    /// Without another `hint`, a new page is pushed.
    private func makeEvent(
        kind: FyreNavigationKind,
        path: String,
        title: String? = nil,
        entryIndex: Int,
        entryKey: String,
        hint: FyrePresentationHint? = .push
    ) throws -> FyreNavigationEvent {
        FyreNavigationEvent(
            tabID: 1,
            kind: kind,
            url: try makeURL(path),
            title: title,
            entryIndex: entryIndex,
            entryKey: entryKey,
            presentationHint: hint
        )
    }

    /// A coordinator with these pages one after the other, `k0` at the bottom, and what it lets the engine do from then on.
    private func makeCoordinator(hints: [FyrePresentationHint]) throws -> (NavigationCoordinator, Moves) {
        let coordinator = NavigationCoordinator()
        for (index, hint) in hints.enumerated() {
            let event = try makeEvent(kind: .committed, path: "/\(index)", entryIndex: index, entryKey: "k\(index)", hint: hint)
            coordinator.handleNavigationEvent(event, currentRoot: index > 0 ? makeRootNode(id: FyreNodeID(index * 10), label: "P\(index - 1)") : nil)
        }
        let moves = Moves()
        coordinator.onMove = { moves.all.append("to \($0.entry.entryKey), left \($0.left.joined(separator: " "))") }
        coordinator.onForget = { moves.all.append("forget \($0)") }
        return (coordinator, moves)
    }

    /// The engine shows a page, in one of the stacks if it is new and pushed. The page can lack the stacks of the one before.
    private func arrive(
        at index: Int, _ key: String, in stack: FyreNodeID? = nil, hint: FyrePresentationHint? = .push, losesStacks: Bool = false,
        _ coordinator: NavigationCoordinator
    ) throws {
        let event = try makeEvent(kind: .committed, path: "/\(key)", entryIndex: index, entryKey: key, hint: hint)
        coordinator.handleNavigationEvent(
            event, sharedStack: { stack.map { FyreStackOnPage(id: $0, tags: ["Tab \($0)"]) } }, losesStack: { _ in losesStacks },
            leavePage: { nil }
        )
    }

    @MainActor
    private final class Moves {
        var all: [String] = []
    }

    // MARK: - Initial Load & Push

    @Test("Initial .committed navigation sets rootEntry with empty path")
    func initialCommittedSetsRootWithEmptyPath() throws {
        let coordinator = NavigationCoordinator()
        #expect(coordinator.rootEntry == nil)
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.currentEntryIndex == 0)
        #expect(coordinator.coveredPageCount == 0)

        let event = try makeEvent(kind: .committed, path: "/home", title: "Home", entryIndex: 0, entryKey: "k0")
        coordinator.handleNavigationEvent(event, currentRoot: makeRootNode(id: 1, label: "Home"))

        let root = try #require(coordinator.rootEntry)
        #expect(root.id == "k0")
        #expect(root.entryIndex == 0)
        #expect(root.url == event.url)
        #expect(root.title == "Home")
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.currentEntryIndex == 0)
        #expect(coordinator.coveredPageCount == 0)
    }

    @Test(".sameDocumentPush grows path and keeps the page before it")
    func sameDocumentPushGrowsPathAndKeepsPage() throws {
        let coordinator = NavigationCoordinator()
        let homeRoot = makeRootNode(id: 1, label: "Home DOM")

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/home", title: "Home", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/detail", title: "Detail", entryIndex: 1, entryKey: "k1"),
            currentRoot: homeRoot
        )

        #expect(coordinator.rootEntry?.id == "k0")
        #expect(coordinator.path.map(\.id) == ["k1"])
        #expect(coordinator.currentEntryIndex == 1)
        #expect(coordinator.coveredPageCount == 1)

        let captured = try #require(coordinator.coveredPage(for: "k0"))
        #expect(captured.root?.textContent == "Home DOM")
    }

    @Test(".committed push grows path across multiple screens and keeps the page of each")
    func committedPushGrowsPathAndKeepsPagesAcrossMultipleScreens() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/s0", title: "S0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/s1", title: "S1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 10, label: "Screen 0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/s2", title: "S2", entryIndex: 2, entryKey: "k2"),
            currentRoot: makeRootNode(id: 20, label: "Screen 1")
        )

        #expect(coordinator.rootEntry?.id == "k0")
        #expect(coordinator.path.map(\.id) == ["k1", "k2"])
        #expect(coordinator.currentEntryIndex == 2)
        #expect(coordinator.coveredPageCount == 2)
        #expect(coordinator.coveredPage(for: "k0")?.root?.textContent == "Screen 0")
        #expect(coordinator.coveredPage(for: "k1")?.root?.textContent == "Screen 1")
        #expect(coordinator.coveredPage(for: "k2") == nil)
    }

    @Test("Of several pages of one document, the one that the user goes to is there again, or else the last one")
    func pagesOfOneDocument() throws {
        let coordinator = NavigationCoordinator()
        let pages = ["Home", "First state", "Second state"].map { makeRootNode(id: 1, label: $0) }
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: nil
        )
        for (index, page) in pages.enumerated() {
            // The page after them is another document.
            let event = try makeEvent(
                kind: index == 2 ? .committed : .sameDocumentPush,
                path: "/\(index + 1)",
                entryIndex: index + 1,
                entryKey: "k\(index + 1)"
            )
            coordinator.handleNavigationEvent(event, currentRoot: page)
        }
        #expect(coordinator.coveredRoot(1) === pages[2])
        coordinator.path.removeLast(2)
        #expect(coordinator.coveredRoot(1) === pages[1])
    }

    // MARK: - Replace

    @Test(".sameDocumentReplace gives the first page another entry")
    func sameDocumentReplaceReplacesRootWithoutGrowingPath() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/login", title: "Login", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentReplace, path: "/dashboard", title: "Dashboard", entryIndex: 0, entryKey: "k0-replaced"),
            currentRoot: makeRootNode(id: 1, label: "Login DOM")
        )

        #expect(coordinator.path.isEmpty)
        #expect(coordinator.rootEntry?.id == "k0" && coordinator.rootEntry?.entryKey == "k0-replaced")
        #expect(coordinator.rootEntry?.title == "Dashboard")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test(".sameDocumentReplace gives the page on top of the stack another entry")
    func sameDocumentReplaceReplacesTopOfPathWithoutGrowingPath() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/root", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/step-1", title: "Step 1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "Root")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentReplace, path: "/step-1b", title: "Step 1B", entryIndex: 1, entryKey: "k1b"),
            currentRoot: makeRootNode(id: 10, label: "Step 1")
        )

        #expect(coordinator.rootEntry?.id == "k0")
        #expect(coordinator.path.count == 1)
        #expect(coordinator.path.last?.id == "k1" && coordinator.path.last?.entryKey == "k1b")
        #expect(coordinator.path.last?.title == "Step 1B")
    }

    // MARK: - Backward & Forward Traversal

    @Test(".sameDocumentTraverse backward by 1 (history.go(-1)) pops top entry and keeps the pages")
    func sameDocumentTraverseBackwardOneStepPopsAndKeepsPages() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "Page 0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2", entryIndex: 2, entryKey: "k2"),
            currentRoot: makeRootNode(id: 10, label: "Page 1")
        )

        // history.go(-1): index 2 -> 1
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/1", title: "Page 1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 20, label: "Page 2")
        )

        #expect(coordinator.path.map(\.id) == ["k1"])
        #expect(coordinator.currentEntryIndex == 1)
        #expect(coordinator.coveredPage(for: "k0")?.root?.textContent == "Page 0")
        #expect(coordinator.coveredPage(for: "k1")?.root?.textContent == "Page 1")
        #expect(coordinator.coveredPage(for: "k2")?.root?.textContent == "Page 2")
    }

    @Test(".sameDocumentTraverse backward by 2 (history.go(-2)) pops exact number of entries and dismisses modals")
    func sameDocumentTraverseBackwardMultipleStepsPopsExactCount() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "P0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2", entryIndex: 2, entryKey: "k2"),
            currentRoot: makeRootNode(id: 10, label: "P1")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/3", entryIndex: 3, entryKey: "k3", hint: .sheet),
            currentRoot: makeRootNode(id: 20, label: "P2")
        )
        #expect(coordinator.path.map(\.id) == ["k1", "k2"])
        #expect(coordinator.modals.last?.id == "k3")

        // history.go(-2) from index 3 -> index 1: dismisses sheet at index 3 AND pops k2 at index 2.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 30, label: "Sheet")
        )
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.path.map(\.id) == ["k1"])
        #expect(coordinator.currentEntryIndex == 1)

        // Push k2b then history.go(-2) all the way to root (index 0).
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2b", entryIndex: 2, entryKey: "k2b"),
            currentRoot: makeRootNode(id: 40, label: "P1")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: makeRootNode(id: 50, label: "P2b")
        )
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.rootEntry?.id == "k0")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test(".sameDocumentTraverse forward (history.go(+1)) pushes entry back onto path cleanly")
    func sameDocumentTraverseForwardPushesEntryBackCleanly() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", title: "One", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "P0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/0", title: "Zero", entryIndex: 0, entryKey: "k0"),
            currentRoot: makeRootNode(id: 10, label: "P1")
        )
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.currentEntryIndex == 0)

        // Forward traverse back to index 1.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/1", title: "One", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 20, label: "P0 revisited")
        )
        #expect(coordinator.path.map(\.id) == ["k1"])
        #expect(coordinator.currentEntryIndex == 1)
    }

    @Test(".sameDocumentTraverse at same index updates metadata in place without duplicating entries")
    func sameDocumentTraverseSameIndexUpdatesMetadataInPlace() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", title: "Old Title", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "P0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/1", title: "New Title", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 10, label: "P1")
        )

        #expect(coordinator.path.count == 1)
        #expect(coordinator.path.first?.title == "New Title")
        #expect(coordinator.currentEntryIndex == 1)
    }

    // MARK: - Presentation Hints

    @Test("Presentation hint .sheet opens a sheet without modifying path, and a regular push closes it")
    func presentationHintSheetSetsActiveSheetAndKeepsPage() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/home", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/compose", title: "Compose", entryIndex: 1, entryKey: "k1", hint: .sheet),
            currentRoot: makeRootNode(id: 1, label: "Home")
        )

        #expect(coordinator.path.isEmpty)
        #expect(coordinator.modals.map(\.id) == ["k1"])
        #expect(coordinator.modals.last?.title == "Compose")
        #expect(coordinator.coveredPage(for: "k0") != nil)

        // A regular push closes the sheet and appends to path.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/sent", entryIndex: 2, entryKey: "k2", hint: .push),
            currentRoot: makeRootNode(id: 10, label: "Compose")
        )
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.path.map(\.id) == ["k2"])
        #expect(coordinator.coveredPage(for: "k1") != nil)
    }

    @Test("Presentation hint .fullScreenCover opens a cover and keeps the page behind it")
    func presentationHintFullScreenCoverSetsActiveCoverAndKeepsPage() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/home", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/sheet", entryIndex: 1, entryKey: "k1", hint: .sheet),
            currentRoot: makeRootNode(id: 1, label: "Home")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/camera", title: "Camera", entryIndex: 2, entryKey: "k2", hint: .fullScreenCover),
            currentRoot: makeRootNode(id: 10, label: "Sheet")
        )

        #expect(coordinator.modals.map(\.id) == ["k1", "k2"])
        #expect(coordinator.modals.last?.title == "Camera")
        #expect(coordinator.coveredPage(for: "k1") != nil)
    }

    @Test("Presentation hint .popToRoot clears path, and closes every sheet and cover")
    func presentationHintPopToRootClearsPathAndAllModals() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "P0")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2", entryIndex: 2, entryKey: "k2", hint: .sheet),
            currentRoot: makeRootNode(id: 10, label: "P1")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/3", entryIndex: 3, entryKey: "k3", hint: .fullScreenCover),
            currentRoot: makeRootNode(id: 20, label: "Sheet")
        )

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/home", title: "Fresh Root", entryIndex: 0, entryKey: "k-root", hint: .popToRoot),
            currentRoot: makeRootNode(id: 30, label: "Cover")
        )

        #expect(coordinator.path.isEmpty)
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.rootEntry?.id == "k-root")
        #expect(coordinator.rootEntry?.title == "Fresh Root")
        #expect(coordinator.currentEntryIndex == 0)
    }

    // MARK: - User Swipe-Back & Modal Dismissal

    @Test("A step back says where it leads, and which pages the user leaves")
    func stepsBack() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push, .push, .push])
        // Nobody has gone back.
        coordinator.path = coordinator.path
        #expect(moves.all.isEmpty)

        coordinator.path.removeLast()
        #expect(moves.all == ["to k2, left k3"])
        #expect(coordinator.path.map(\.id) == ["k1", "k2"])
        #expect(coordinator.currentEntryIndex == 2)

        coordinator.path = []
        #expect(moves.all.last == "to k0, left k2 k1")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test("What the engine takes away is no step of the user")
    func engineGoesBack() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push, .sheet])
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: nil
        )
        #expect(coordinator.path.isEmpty && coordinator.modals.isEmpty)
        #expect(moves.all.isEmpty)
        // As in a browser, a new page drops the ones after it.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/new", entryIndex: 1, entryKey: "new"), currentRoot: nil
        )
        #expect(moves.all == ["forget k1", "forget k2"])
    }

    @Test("Closing a sheet leads to the page behind it")
    func sheetCloses() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push, .sheet])
        #expect(coordinator.modals.last?.id == "k2" && coordinator.currentEntryIndex == 2)
        coordinator.modals.removeLast()
        #expect(moves.all == ["to k1, left k2"])
        #expect(coordinator.currentEntryIndex == 1)
    }

    /// How two pages come that open in front of each other.
    nonisolated static let pairs: [[FyrePresentationHint]] = [
        [.sheet, .sheet], [.sheet, .fullScreenCover], [.fullScreenCover, .sheet], [.fullScreenCover, .fullScreenCover],
    ]

    @Test("Closing a sheet or a cover leads to the one behind it, and closing that one also closes what is in front of it", arguments: pairs)
    func modalOnModal(hints: [FyrePresentationHint]) throws {
        var (coordinator, moves) = try makeCoordinator(hints: [.push] + hints)
        #expect(coordinator.modals.map(\.id) == ["k1", "k2"] && coordinator.modals.map(\.presentationHint) == hints)
        #expect(coordinator.topEntry?.id == "k2" && coordinator.places.map(\.id) == ["k2", "k1", "k0"])
        coordinator.modals.removeLast()
        #expect(moves.all == ["to k1, left k2"])
        #expect(coordinator.modals.map(\.id) == ["k1"] && coordinator.currentEntryIndex == 1)
        try arrive(at: 1, "k1", hint: hints[0], coordinator)
        #expect(coordinator.modals.map(\.id) == ["k1"] && coordinator.topEntry?.id == "k1")

        (coordinator, moves) = try makeCoordinator(hints: [.push] + hints)
        coordinator.modals = []
        #expect(moves.all == ["to k0, left k2 k1"])
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test("Steps through the history, a page in place and a push find their place among several sheets and covers", arguments: pairs)
    func modalsInHistory(hints: [FyrePresentationHint]) throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push] + hints)
        // The next page stays in the one in front.
        try arrive(at: 3, "k3", hint: nil, coordinator)
        #expect(coordinator.modals.map(\.id) == ["k1", "k2"] && coordinator.modals.map(\.entryKey) == ["k1", "k3"])
        for (index, key, open) in [(1, "k1", ["k1"]), (3, "k3", ["k1", "k3"]), (2, "k2", ["k1", "k2"]), (0, "k0", []), (1, "k1", ["k1"])] {
            try arrive(at: index, key, hint: index == 0 ? .push : index == 1 ? hints[0] : hints[1], coordinator)
            #expect(coordinator.modals.map(\.entryKey) == open && coordinator.activeEntryKey == key)
        }
        #expect(moves.all.isEmpty)
        // Another one can open there instead.
        try arrive(at: 2, "new", hint: hints[1], coordinator)
        #expect(coordinator.modals.map(\.id) == ["k1", "new"] && moves.all == ["forget k2", "forget k3"])
        // Without a stack on it, no sheet can show a push.
        try arrive(at: 3, "pushed", coordinator)
        #expect(coordinator.modals.isEmpty && coordinator.path.map(\.id) == ["pushed"])
        coordinator.path = []
        #expect(moves.all.last == "to k0, left pushed new k1")
    }

    @Test("Only what the user closes can ask, and until then everything stays open")
    func modalThatAsks() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .sheet, .sheet])
        coordinator.entryThatCanAsk = 1
        #expect(!coordinator.canAsk(beforeLeaving: try #require(coordinator.modals.last)))
        #expect(coordinator.canAsk(beforeLeaving: try #require(coordinator.modals.first)))
        coordinator.modals.removeLast()
        #expect(!coordinator.isHoldingStep && coordinator.modals.map(\.id) == ["k1"])
        coordinator.modals.removeLast()
        #expect(coordinator.isHoldingStep && coordinator.modals.map(\.id) == ["k1"])
        #expect(moves.all == ["to k1, left k2", "to k0, left k1"])
    }

    @Test("After a restart, each sheet opens when the page below it is there, unless the user goes elsewhere", arguments: [false, true])
    func restoredModals(isImpatient: Bool) throws {
        let saved = try #require(try makeCoordinator(hints: [.push, .push, .sheet, .fullScreenCover]).0.saved)
        let (coordinator, moves) = try makeCoordinator(hints: [.push])
        func load(_ index: Int, hint: FyrePresentationHint) throws {
            try arrive(at: index, "k\(index)", hint: hint, coordinator)
            coordinator.openRestoredModal()
        }
        #expect(coordinator.restore(saved)?.entryKey == "k1")
        #expect(coordinator.path.map(\.id) == ["k1"] && coordinator.modals.isEmpty)
        try load(1, hint: .push)
        #expect(coordinator.modals.map(\.id) == ["k2"] && moves.all == ["to k2, left "])
        // Until everything is open, the tab still saves all of it.
        #expect(coordinator.saved?.urls.map(\.path).contains("/3") == true)
        if isImpatient {
            coordinator.modals.removeLast()
            try load(1, hint: .push)
            #expect(coordinator.modals.isEmpty && coordinator.topEntry?.id == "k1")
        } else {
            try load(2, hint: .sheet)
            #expect(coordinator.modals.map(\.id) == ["k2", "k3"] && moves.all.last == "to k3, left ")
            try load(3, hint: .fullScreenCover)
            #expect(coordinator.modals.map(\.presentationHint) == [.sheet, .fullScreenCover] && moves.all.count == 2)
            coordinator.modals.removeLast()
            #expect(moves.all.last == "to k2, left k3")
        }
    }

    @Test("A step back also leaves a page on a sheet that a new page has closed")
    func closedSheet() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .sheet, .push])
        #expect(coordinator.path.map(\.id) == ["k2"] && coordinator.modals.isEmpty)
        // That one can ask, so the user has to wait.
        coordinator.entryThatCanAsk = 1
        coordinator.path = []
        #expect(moves.all == ["to k0, left k2 k1"])
        #expect(coordinator.isHoldingStep && coordinator.path.map(\.id) == ["k2"])
        coordinator.path = []
        #expect(moves.all.count == 1)
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: nil
        )
        #expect(!coordinator.isHoldingStep && coordinator.path.isEmpty)
    }

    @Test("If a page outside of the history can ask, only a step that leaves such a page waits")
    func pageOutsideCanAsk() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push, .push])
        coordinator.entryThatCanAsk = Int(Int32.max)
        coordinator.path.removeLast()
        #expect(!coordinator.isHoldingStep && coordinator.path.count == 1)
        #expect(moves.all == ["to k1, left k2"])
    }

    @Test("The user can go on before the engine has followed, and no page in between comes back for a moment")
    func fasterThanEngine() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push, .push, .push])
        coordinator.path.removeLast()
        coordinator.path = []
        #expect(moves.all == ["to k2, left k3", "to k0, left k2 k1"])

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/2", entryIndex: 2, entryKey: "k2"), currentRoot: makeRootNode(id: 50, label: "P3")
        )
        #expect(coordinator.path.isEmpty && coordinator.activeEntryKey == "k0")
        #expect(coordinator.coveredPage(for: "k3")?.root?.textContent == "P3")
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: makeRootNode(id: 60, label: "P2")
        )
        #expect(coordinator.path.isEmpty && coordinator.activeCommittedEntryKey == "k0")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test("If only the first of two steps works, the user is where that one leads")
    func secondStepFails() throws {
        for fails in [false, true] {
            let (coordinator, _) = try makeCoordinator(hints: [.push, .push, .push, .push])
            coordinator.path.removeLast()
            coordinator.path = []
            coordinator.handleNavigationEvent(
                try makeEvent(kind: .committed, path: "/2", entryIndex: 2, entryKey: "k2"), currentRoot: nil
            )
            if fails {
                coordinator.undoSteps()
            } else {
                coordinator.handleNavigationEvent(
                    try makeEvent(kind: .sameDocumentTraverse, path: "/2", entryIndex: 2, entryKey: "k2"), currentRoot: nil
                )
            }
            #expect(coordinator.path.map(\.id) == ["k1", "k2"])
            #expect(coordinator.activeEntryKey == "k2" && coordinator.currentEntryIndex == 2)
        }
    }

    @Test("If the engine is somewhere else than the user wants to go, the client shows that page and does not wait")
    func engineIsElsewhere() throws {
        let (coordinator, _) = try makeCoordinator(hints: [.push, .push, .push, .push])
        coordinator.path = []
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/1", entryIndex: 1, entryKey: "k1"), currentRoot: nil
        )
        #expect(coordinator.path.map(\.id) == ["k1"] && coordinator.activeEntryKey == "k1")
        // The answer can still come.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: nil
        )
        #expect(coordinator.path.isEmpty && coordinator.activeEntryKey == "k0")
    }

    @Test("A page that changes its address while the user leaves it does not come back, unless the engine stays there", arguments: [false, true])
    func addressOfPageThatIsLeft(engineStays: Bool) throws {
        let (coordinator, _) = try makeCoordinator(hints: [.push, .push])
        coordinator.path = []
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentReplace, path: "/1?seen", entryIndex: 1, entryKey: "k1"), currentRoot: nil
        )
        #expect(coordinator.path.isEmpty && coordinator.activeEntryKey == "k0")
        let (path, index) = engineStays ? ("/1?seen", 1) : ("/0", 0)
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: path, entryIndex: index, entryKey: "k\(index)"), currentRoot: nil
        )
        #expect(coordinator.path.map(\.id) == (engineStays ? ["k1"] : []))
        #expect(coordinator.activeURL == (try makeURL(path)))
    }

    /// Two pages, each in the stack of another tab. The user goes to the first stack, to the second one, and goes back there.
    private func makeCoordinatorOfFastUser() throws -> (NavigationCoordinator, Moves) {
        let (coordinator, moves) = try makeCoordinator(hints: [.push])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.use(innerStack: 10)
        coordinator.use(innerStack: 20)
        coordinator.goBack(inInnerStack: 20, to: 0)
        // An answer only names its page. So a second step to the same page waits for the first one.
        #expect(moves.all == ["to k1, left ", "to k2, left "])
        return (coordinator, moves)
    }

    @Test(
        "Whoever is back on a page before the engine has followed sees nothing else, whatever steps the engine skips",
        arguments: [[1, 2, 1], [1, 1], [2, 1]]
    )
    func backBeforeEngine(answers: [Int]) throws {
        let (coordinator, moves) = try makeCoordinatorOfFastUser()
        for index in answers {
            try arrive(at: index, "k\(index)", coordinator)
            #expect(coordinator.activeEntryKey == "k1" && coordinator.innerStack(10)?.path.map(\.id) == ["k1"])
            #expect(coordinator.innerStack(20)?.path.isEmpty != false)
        }
        #expect(moves.all.last == "to k1, left k2" && moves.all.count == 3)
        // The client waits for nothing more. When a script goes forward, the user sees that at once.
        try arrive(at: 2, "k2", coordinator)
        #expect(coordinator.activeEntryKey == "k2")
    }

    @Test("When the engine goes elsewhere by itself, a step of which it has not heard is over")
    func engineIsFaster() throws {
        let (coordinator, moves) = try makeCoordinatorOfFastUser()
        try arrive(at: 3, "k3", coordinator)
        for index in [1, 2] { try arrive(at: index, "k\(index)", coordinator) }
        #expect(coordinator.activeEntryKey == "k2")
        #expect(!moves.all.contains("to k1, left k2"))
    }

    @Test("A page that comes back in two tabs at once still has the page below it that the user has left in one of them")
    func pageOfTwoTabs() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push])
        // `k1` in the first tab, and `k2` in front of it in the second one
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.use(innerStack: 10)
        try arrive(at: 1, "k1", coordinator)
        coordinator.goBack(inInnerStack: 10, to: 0)
        try arrive(at: 0, "k0", coordinator)
        coordinator.use(innerStack: 20)
        try arrive(at: 1, "k2", coordinator)
        // `k3` in front of `k2` in the first tab. The user goes back in the second one, and then in the first one.
        try arrive(at: 2, "k3", in: 10, coordinator)
        coordinator.use(innerStack: 20)
        try arrive(at: 1, "k2", coordinator)
        coordinator.goBack(inInnerStack: 20, to: 0)
        try arrive(at: 2, "k1", coordinator)
        coordinator.use(innerStack: 10)
        try arrive(at: 3, "k3", coordinator)
        coordinator.goBack(inInnerStack: 10, to: 0)
        #expect(moves.all.last == "to k2, left k3 k1")
        try arrive(at: 1, "k2", coordinator)
        let stack = try #require(coordinator.innerStack(20))
        #expect(stack.first.id == "k1" && stack.path.map(\.id) == ["k2"])
    }

    @Test("A page that covers everything leaves the stack in which it was, and that one shows the page before")
    func pageComesInFront() throws {
        let (coordinator, _) = try makeCoordinator(hints: [.push])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.use(innerStack: 10)
        try arrive(at: 1, "k1", coordinator)
        // A page without these stacks takes the place of `k1`, and the whole native page. Then a script goes forward to `k2`.
        try arrive(at: 1, "plain", losesStacks: true, coordinator)
        #expect(coordinator.rootEntry?.entryKey == "plain" && coordinator.path.isEmpty)
        try arrive(at: 2, "k2", coordinator)
        #expect(coordinator.path.map(\.id) == ["k2"])
        #expect(!coordinator.innerStacks.contains { $0.shows("k2") })
        #expect(coordinator.rootEntry.map { coordinator.frontEntry(of: $0).entryKey } == "plain")
    }

    @Test("What is around the stacks of a page never comes from one that is gone for good")
    func frontThatIsGone() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.goBack(inInnerStack: 20, to: 0)
        try arrive(at: 1, "k1", coordinator)
        // A page without these stacks takes the place of `k1`, and the whole native page.
        try arrive(at: 1, "plain", losesStacks: true, coordinator)
        #expect(moves.all.last == "forget k1")
        // A script goes back, forward over both pages, and back again.
        for (index, key) in [(0, "k0"), (2, "k2"), (1, "plain")] {
            try arrive(at: index, key, losesStacks: key == "plain", coordinator)
            #expect(coordinator.rootEntry.map { coordinator.frontEntry(of: $0).entryKey } != "k1")
        }
        #expect(coordinator.path.isEmpty && coordinator.rootEntry.map { coordinator.frontEntry(of: $0).entryKey } == "plain")
    }

    // MARK: - In Place

    @Test("Pages in place share a native page, and its back button leaves all of them")
    func inPlace() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, .push])
        try arrive(at: 2, "k2", hint: nil, coordinator)
        try arrive(at: 3, "k3", hint: nil, coordinator)
        #expect(coordinator.path.map(\.id) == ["k1"] && coordinator.path.map(\.entryKey) == ["k3"])
        // A script goes back and forward on it. A view still has the first entry, and finds out which one it is now.
        let entry = try #require(coordinator.path.first)
        for (index, key) in [(2, "k2"), (1, "k1"), (3, "k3")] {
            try arrive(at: index, key, hint: nil, coordinator)
            #expect(coordinator.path.map(\.id) == ["k1"] && coordinator.activeEntryKey == key)
            #expect(coordinator.current(entry).entryKey == key)
        }
        #expect(moves.all.isEmpty)
        coordinator.path = []
        #expect(coordinator.activeEntryKey == "k0" && moves.all == ["to k0, left k3 k2 k1"])
        // The page still slides away.
        #expect(coordinator.current(entry).entryKey == "k3")
    }

    @Test("The first native page has nothing to go back to, although the history has")
    func inPlaceOnFirstPage() throws {
        let (coordinator, _) = try makeCoordinator(hints: [.push])
        try arrive(at: 1, "k1", hint: nil, coordinator)
        #expect(coordinator.path.isEmpty && coordinator.rootEntry?.id == "k0" && coordinator.rootEntry?.entryKey == "k1")
        #expect(coordinator.currentEntryIndex == 1)
    }

    @Test("On a sheet or a cover, a page in place stays there, and closing it leaves both", arguments: [
        FyrePresentationHint.sheet, .fullScreenCover,
    ])
    func inPlaceOnSheet(hint: FyrePresentationHint) throws {
        let (coordinator, moves) = try makeCoordinator(hints: [.push, hint])
        try arrive(at: 2, "k2", hint: nil, coordinator)
        let entry = try #require(coordinator.topPlace)
        #expect(entry.id == "k1" && entry.entryKey == "k2" && entry.presentationHint == hint && coordinator.path.isEmpty)
        coordinator.modals.removeLast()
        #expect(moves.all == ["to k0, left k2 k1"])
    }

    @Test("In the stack of a tab, a page in place stays in that stack. Without the tabs, it takes the whole native page until the user comes back")
    func inPlaceInStack() throws {
        let (coordinator, _) = try makeCoordinator(hints: [.push])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", hint: nil, coordinator)
        #expect(coordinator.innerStack(10)?.path.map(\.id) == ["k1"] && coordinator.innerStack(10)?.path.map(\.entryKey) == ["k2"])
        try arrive(at: 3, "plain", hint: nil, losesStacks: true, coordinator)
        #expect(coordinator.rootEntry?.entryKey == "plain" && coordinator.path.isEmpty && coordinator.innerStacks.allSatisfy(\.path.isEmpty))
        try arrive(at: 2, "k2", hint: nil, coordinator)
        #expect(coordinator.innerStack(10)?.path.map(\.entryKey) == ["k2"] && coordinator.innerStack(10)?.first.entryKey == "k0")
    }

    // MARK: - Covered Pages & Reset

    @Test("Only the newest maxCoveredPages pages stay, also when that number becomes smaller")
    func onlyNewestPagesStay() throws {
        let coordinator = NavigationCoordinator(maxCoveredPages: 3)

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        // Push k1, k2, k3, k4 -> k0, k1, k2 and k3 are covered; k0 must go (3 at most).
        for step in 1...4 {
            coordinator.handleNavigationEvent(
                try makeEvent(kind: .sameDocumentPush, path: "/\(step)", entryIndex: step, entryKey: "k\(step)"),
                currentRoot: makeRootNode(id: FyreNodeID(step * 10), label: "Outgoing \(step - 1)")
            )
        }

        #expect(coordinator.coveredPageCount == 3)
        #expect(coordinator.coveredPage(for: "k0") == nil)
        #expect(coordinator.coveredPage(for: "k1") != nil)
        #expect(coordinator.coveredPage(for: "k2") != nil)
        #expect(coordinator.coveredPage(for: "k3") != nil)

        // Lowering maxCoveredPages immediately drops the oldest pages (k1, k2) and keeps only k3.
        coordinator.maxCoveredPages = 1
        #expect(coordinator.coveredPageCount == 1)
        #expect(coordinator.coveredPage(for: "k1") == nil)
        #expect(coordinator.coveredPage(for: "k2") == nil)
        #expect(coordinator.coveredPage(for: "k3") != nil)
    }

    @Test("dropCoveredPages keeps only what is on the screen, and reset() clears all navigation state")
    func dropCoveredPagesAndResetClearState() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "Root")
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2", entryIndex: 2, entryKey: "k2", hint: .sheet),
            currentRoot: makeRootNode(id: 10, label: "Detail")
        )
        #expect(coordinator.coveredPageCount == 2)

        coordinator.dropCoveredPages()
        // This page is still visible behind the sheet.
        #expect(coordinator.coveredPageCount == 1)
        #expect(coordinator.coveredPage(for: "k1") != nil)
        #expect(coordinator.path.count == 1)
        #expect(coordinator.modals.last?.id == "k2")

        coordinator.reset()
        #expect(coordinator.rootEntry == nil)
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.currentEntryIndex == 0)
        #expect(coordinator.coveredPageCount == 0)
    }

    // MARK: - Multi-Step User Pop, Swipe-Back, Modals & Covered Page Regressions

    @Test("Interactive swipe-back keeps the outgoing page under the popped entry key rather than the target root key")
    func interactiveSwipeBackKeepsPageUnderPoppedKey() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "Home")
        )
        #expect(coordinator.path.map(\.id) == ["k1"])

        // Interactive swipe-back empties path before engine responds.
        coordinator.path = []
        #expect(coordinator.path.isEmpty)

        // Engine responds with root k0 while outgoing DOM is still Detail (k1).
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: makeRootNode(id: 10, label: "Detail Outgoing")
        )
        #expect(coordinator.coveredPage(for: "k1")?.root?.textContent == "Detail Outgoing")
        #expect(coordinator.coveredPage(for: "k0")?.root?.textContent == "Home")
    }

    @Test("A sheet opens on a cover, and a cover on that; forward traverse closes all of them")
    func modalTransitionsAndForwardTraversalClearStaleModals() throws {
        let coordinator = NavigationCoordinator()

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/cover", entryIndex: 1, entryKey: "k1", hint: .fullScreenCover),
            currentRoot: nil
        )
        #expect(coordinator.modals.map(\.id) == ["k1"])

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/sheet", entryIndex: 2, entryKey: "k2", hint: .sheet),
            currentRoot: nil
        )
        #expect(coordinator.modals.map(\.id) == ["k1", "k2"])

        // Stack a cover over sheet, then forward-traverse to regular .push -> closes all modals.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/cover2", entryIndex: 3, entryKey: "k3", hint: .fullScreenCover),
            currentRoot: nil
        )
        #expect(coordinator.modals.map(\.id) == ["k1", "k2", "k3"])

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/next", entryIndex: 4, entryKey: "k4", hint: .push),
            currentRoot: nil
        )
        #expect(coordinator.modals.isEmpty)
        #expect(coordinator.path.map(\.id) == ["k4"])
    }

    @Test("Empty entryKey synthesizes unique fallback IDs and path deduplicates entries with monotonic entryIndex")
    func emptyEntryKeySynthesisAndPathDeduplication() throws {
        let coordinator = NavigationCoordinator()
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: ""),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/1", entryIndex: 1, entryKey: ""),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/2", entryIndex: 2, entryKey: ""),
            currentRoot: nil
        )

        let rootID = try #require(coordinator.rootEntry?.id)
        #expect(!rootID.isEmpty)
        #expect(coordinator.path.count == 2)
        #expect(Set([rootID] + coordinator.path.map(\.id)).count == 3)

        // Pushing a duplicate ID already in path deduplicates instead of appending a second copy.
        let firstPathID = coordinator.path[0].id
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1-updated", title: "Updated", entryIndex: 1, entryKey: firstPathID),
            currentRoot: nil
        )
        #expect(coordinator.path.count == 1)
        #expect(coordinator.path[0].id == firstPathID)
        #expect(coordinator.path[0].title == "Updated")
    }

    @Test("coveredPage(for:) changes nothing, coveredPageCount can be observed, and replace and popToRoot keep no page")
    func lruRecencyRefreshObservableCountAndPopToRootEviction() throws {
        let coordinator = NavigationCoordinator(maxCoveredPages: 2)
        let spy = NavigationObservationSpy()
        withObservationTracking {
            _ = coordinator.coveredPageCount
        } onChange: {
            spy.markFired()
        }

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 1, label: "P0")
        )
        #expect(spy.fired == true)
        #expect(coordinator.coveredPageCount == 1)

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/2", entryIndex: 2, entryKey: "k2"),
            currentRoot: makeRootNode(id: 10, label: "P1")
        )
        #expect(coordinator.coveredPageCount == 2)

        // Reading coveredPage(for:) from SwiftUI View.body must be strictly read-only:
        // it must NOT change the order or trigger observation invalidation.
        let readSpy = NavigationObservationSpy()
        withObservationTracking {
            _ = coordinator.coveredPageCount
            _ = coordinator.coveredPage(for: "k0")
        } onChange: {
            readSpy.markFired()
        }
        #expect(coordinator.coveredPage(for: "k0") != nil)
        #expect(readSpy.fired == false)

        // Push k3 -> because coveredPage(for: "k0") did NOT change the order,
        // the oldest page (k0) goes while the newer k1 and k2 stay.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentPush, path: "/3", entryIndex: 3, entryKey: "k3"),
            currentRoot: makeRootNode(id: 20, label: "P2")
        )
        #expect(coordinator.coveredPageCount == 2)
        #expect(coordinator.coveredPage(for: "k0") == nil)
        #expect(coordinator.coveredPage(for: "k1") != nil)
        #expect(coordinator.coveredPage(for: "k2") != nil)

        // .sameDocumentReplace must NOT keep outgoing k3.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentReplace, path: "/3b", entryIndex: 3, entryKey: "k3b"),
            currentRoot: makeRootNode(id: 30, label: "P3")
        )
        #expect(coordinator.coveredPage(for: "k3") == nil)

        // .popToRoot does not keep k3b and drops the pages that nobody can reach.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/root-new", entryIndex: 0, entryKey: "k-root", hint: .popToRoot),
            currentRoot: makeRootNode(id: 40, label: "P3b")
        )
        #expect(coordinator.coveredPageCount == 0)
    }
}
