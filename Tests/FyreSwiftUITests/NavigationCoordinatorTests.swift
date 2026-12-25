import Foundation
import Observation
import Synchronization
import Testing
@testable import FyreBridge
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

    private func makeEvent(
        kind: FyreNavigationKind,
        path: String,
        title: String? = nil,
        entryIndex: Int,
        entryKey: String,
        hint: FyrePresentationHint? = nil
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
    private func makeCoordinator(hints: [FyrePresentationHint?]) throws -> (NavigationCoordinator, Moves) {
        let coordinator = NavigationCoordinator()
        for (index, hint) in hints.enumerated() {
            let event = try makeEvent(kind: .committed, path: "/\(index)", entryIndex: index, entryKey: "k\(index)", hint: hint)
            coordinator.handleNavigationEvent(event, currentRoot: index > 0 ? makeRootNode(id: FyreNodeID(index * 10), label: "P\(index - 1)") : nil)
        }
        let moves = Moves()
        coordinator.onMove = { moves.all.append("to \($0.entry.id), left \($0.left.joined(separator: " "))") }
        coordinator.onForget = { moves.all.append("forget \($0)") }
        return (coordinator, moves)
    }

    /// The engine shows a page, in one of the stacks if it is new.
    private func arrive(at index: Int, _ key: String, in stack: FyreNodeID? = nil, _ coordinator: NavigationCoordinator) throws {
        let event = try makeEvent(kind: .committed, path: "/\(key)", entryIndex: index, entryKey: key)
        coordinator.handleNavigationEvent(event, sharedStack: { stack }, leavePage: { nil })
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
        #expect(coordinator.activeSheet == nil)
        #expect(coordinator.activeFullScreenCover == nil)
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
        #expect(captured.root.textContent == "Home DOM")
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
        #expect(coordinator.coveredPage(for: "k0")?.root.textContent == "Screen 0")
        #expect(coordinator.coveredPage(for: "k1")?.root.textContent == "Screen 1")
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

    @Test(".sameDocumentReplace replaces rootEntry without growing path when path is empty")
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
        #expect(coordinator.rootEntry?.id == "k0-replaced")
        #expect(coordinator.rootEntry?.title == "Dashboard")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test(".sameDocumentReplace replaces top path entry without growing path")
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
        #expect(coordinator.path.last?.id == "k1b")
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
        #expect(coordinator.coveredPage(for: "k0")?.root.textContent == "Page 0")
        #expect(coordinator.coveredPage(for: "k1")?.root.textContent == "Page 1")
        #expect(coordinator.coveredPage(for: "k2")?.root.textContent == "Page 2")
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
        #expect(coordinator.activeSheet?.id == "k3")

        // history.go(-2) from index 3 -> index 1: dismisses sheet at index 3 AND pops k2 at index 2.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/1", entryIndex: 1, entryKey: "k1"),
            currentRoot: makeRootNode(id: 30, label: "Sheet")
        )
        #expect(coordinator.activeSheet == nil)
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

    @Test("Presentation hint .sheet sets activeSheet without modifying path and clears on regular push")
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
        #expect(coordinator.activeSheet?.id == "k1")
        #expect(coordinator.activeSheet?.title == "Compose")
        #expect(coordinator.activeFullScreenCover == nil)
        #expect(coordinator.coveredPage(for: "k0") != nil)

        // A regular push clears activeSheet and appends to path.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/sent", entryIndex: 2, entryKey: "k2", hint: .push),
            currentRoot: makeRootNode(id: 10, label: "Compose")
        )
        #expect(coordinator.activeSheet == nil)
        #expect(coordinator.path.map(\.id) == ["k2"])
        #expect(coordinator.coveredPage(for: "k1") != nil)
    }

    @Test("Presentation hint .fullScreenCover sets activeFullScreenCover and keeps the page behind it")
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

        #expect(coordinator.activeSheet?.id == "k1")
        #expect(coordinator.activeFullScreenCover?.id == "k2")
        #expect(coordinator.activeFullScreenCover?.title == "Camera")
        #expect(coordinator.coveredPage(for: "k1") != nil)
    }

    @Test("Presentation hint .popToRoot clears path, activeSheet, and activeFullScreenCover")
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
        #expect(coordinator.activeSheet == nil)
        #expect(coordinator.activeFullScreenCover == nil)
        #expect(coordinator.rootEntry?.id == "k-root")
        #expect(coordinator.rootEntry?.title == "Fresh Root")
        #expect(coordinator.currentEntryIndex == 0)
    }

    // MARK: - User Swipe-Back & Modal Dismissal

    @Test("A step back says where it leads, and which pages the user leaves")
    func stepsBack() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [nil, nil, nil, nil])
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
        let (coordinator, moves) = try makeCoordinator(hints: [nil, nil, .sheet])
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: nil
        )
        #expect(coordinator.path.isEmpty && coordinator.activeSheet == nil)
        #expect(moves.all.isEmpty)
        // As in a browser, a new page drops the ones after it.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/new", entryIndex: 1, entryKey: "new"), currentRoot: nil
        )
        #expect(moves.all == ["forget k1", "forget k2"])
    }

    @Test("Closing a sheet leads to the page behind it")
    func sheetCloses() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [nil, nil, .sheet])
        #expect(coordinator.activeSheet?.id == "k2" && coordinator.currentEntryIndex == 2)
        coordinator.activeSheet = nil
        #expect(moves.all == ["to k1, left k2"])
        #expect(coordinator.currentEntryIndex == 1)
    }

    @Test("Closing a cover leads to the sheet behind it, and closing the sheet also closes its cover")
    func coverOnSheet() throws {
        var (coordinator, moves) = try makeCoordinator(hints: [nil, .sheet, .fullScreenCover])
        coordinator.activeFullScreenCover = nil
        #expect(moves.all == ["to k1, left k2"])
        #expect(coordinator.activeSheet?.id == "k1" && coordinator.currentEntryIndex == 1)

        (coordinator, moves) = try makeCoordinator(hints: [nil, .sheet, .fullScreenCover])
        coordinator.activeSheet = nil
        #expect(coordinator.activeSheet == nil && coordinator.activeFullScreenCover == nil)
        #expect(moves.all == ["to k0, left k2 k1"])
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test("A step back also leaves a page on a sheet that a new page has closed")
    func closedSheet() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [nil, .sheet, .push])
        #expect(coordinator.path.map(\.id) == ["k2"] && coordinator.activeSheet == nil)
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
        let (coordinator, moves) = try makeCoordinator(hints: [nil, nil, nil])
        coordinator.entryThatCanAsk = Int(Int32.max)
        coordinator.path.removeLast()
        #expect(!coordinator.isHoldingStep && coordinator.path.count == 1)
        #expect(moves.all == ["to k1, left k2"])
    }

    @Test("The user can go on before the engine has followed, and no page in between comes back for a moment")
    func fasterThanEngine() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [nil, nil, nil, nil])
        coordinator.path.removeLast()
        coordinator.path = []
        #expect(moves.all == ["to k2, left k3", "to k0, left k2 k1"])

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/2", entryIndex: 2, entryKey: "k2"), currentRoot: makeRootNode(id: 50, label: "P3")
        )
        #expect(coordinator.path.isEmpty && coordinator.activeEntryKey == "k0")
        #expect(coordinator.coveredPage(for: "k3")?.root.textContent == "P3")
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/0", entryIndex: 0, entryKey: "k0"), currentRoot: makeRootNode(id: 60, label: "P2")
        )
        #expect(coordinator.path.isEmpty && coordinator.activeCommittedEntryKey == "k0")
        #expect(coordinator.currentEntryIndex == 0)
    }

    @Test("If only the first of two steps works, the user is where that one leads")
    func secondStepFails() throws {
        for fails in [false, true] {
            let (coordinator, _) = try makeCoordinator(hints: [nil, nil, nil, nil])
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
        let (coordinator, _) = try makeCoordinator(hints: [nil, nil, nil, nil])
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
        let (coordinator, _) = try makeCoordinator(hints: [nil, nil])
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
        let (coordinator, moves) = try makeCoordinator(hints: [nil])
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
        let (coordinator, moves) = try makeCoordinator(hints: [nil])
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
        let (coordinator, _) = try makeCoordinator(hints: [nil])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.use(innerStack: 10)
        try arrive(at: 1, "k1", coordinator)
        // A page without these stacks takes the place of `k1` and covers everything. Then a script goes forward to `k2`.
        try arrive(at: 1, "plain", coordinator)
        #expect(coordinator.innerStack(20)?.path.map(\.id) == ["k2"])
        try arrive(at: 2, "k2", coordinator)
        #expect(coordinator.path.map(\.id) == ["plain", "k2"])
        #expect(!coordinator.innerStacks.contains { $0.shows("k2") })
        #expect(coordinator.rootEntry.map { coordinator.frontEntry(of: $0).id } == "k0")
    }

    @Test("What is around the stacks of a page never comes from one that is gone for good")
    func frontThatIsGone() throws {
        let (coordinator, moves) = try makeCoordinator(hints: [nil])
        try arrive(at: 1, "k1", in: 10, coordinator)
        try arrive(at: 2, "k2", in: 20, coordinator)
        coordinator.goBack(inInnerStack: 20, to: 0)
        try arrive(at: 1, "k1", coordinator)
        // A page without these stacks takes the place of `k1` and covers everything.
        try arrive(at: 1, "plain", coordinator)
        #expect(moves.all.last == "forget k1")
        coordinator.path = []
        try arrive(at: 0, "k0", coordinator)
        // A script goes forward and back.
        try arrive(at: 2, "k2", coordinator)
        try arrive(at: 1, "plain", coordinator)
        #expect(coordinator.rootEntry.map { coordinator.frontEntry(of: $0).id } == "k0")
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
        #expect(coordinator.activeSheet?.id == "k2")

        coordinator.reset()
        #expect(coordinator.rootEntry == nil)
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.activeSheet == nil)
        #expect(coordinator.activeFullScreenCover == nil)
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
        #expect(coordinator.coveredPage(for: "k1")?.root.textContent == "Detail Outgoing")
        #expect(coordinator.coveredPage(for: "k0")?.root.textContent == "Home")
    }

    @Test("Transitioning from fullScreenCover to sheet clears cover; forward traverse clears both modals")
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
        #expect(coordinator.activeFullScreenCover?.id == "k1")

        // Transitioning to .sheet clears activeFullScreenCover.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/sheet", entryIndex: 2, entryKey: "k2", hint: .sheet),
            currentRoot: nil
        )
        #expect(coordinator.activeFullScreenCover == nil)
        #expect(coordinator.activeSheet?.id == "k2")

        // Stack a cover over sheet, then forward-traverse to regular .push -> clears both modals.
        coordinator.handleNavigationEvent(
            try makeEvent(kind: .committed, path: "/cover2", entryIndex: 3, entryKey: "k3", hint: .fullScreenCover),
            currentRoot: nil
        )
        #expect(coordinator.activeSheet?.id == "k2")
        #expect(coordinator.activeFullScreenCover?.id == "k3")

        coordinator.handleNavigationEvent(
            try makeEvent(kind: .sameDocumentTraverse, path: "/next", entryIndex: 4, entryKey: "k4", hint: .push),
            currentRoot: nil
        )
        #expect(coordinator.activeSheet == nil)
        #expect(coordinator.activeFullScreenCover == nil)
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
