import Foundation
import Observation
import SwiftUI
import Synchronization
#if os(macOS)
import AppKit
#endif
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

// MARK: - Local Test Doubles & Helpers

/// The place in the paint order that the engine has last heard of, for each element on the screen.
private final class PaintPlaces: Sendable {
    private let places = Mutex<[FyreNodeID: Int]>([:])
    var all: [FyreNodeID: Int] { places.withLock { $0 } }
    func hear(_ report: GeometrySnapshot.Report) {
        guard case .element(let id, let geometry) = report, geometry.isRendered else { return }
        places.withLock { $0[id] = geometry.zOrder }
    }
}

private final class ObservationFlag: Sendable {
    private let flag = Mutex(false)
    var value: Bool { flag.withLock { $0 } }
    func mark() { flag.withLock { $0 = true } }
}

private enum SimulatedOpenFailureError: Error, LocalizedError {
    case transientFailure

    var errorDescription: String? {
        "Simulated transient createTab failure"
    }
}

/// Controllable mock host supporting suspension gates on `start()`, `createTab()`, and `shutdown()`,
/// plus recording exact `goHistory(tabID:delta:)` deltas and optional dialog emission during `createTab()`.
private final class GatedTestHost: HostInFront, Sendable {
    private struct GateState: Sendable {
        var holdStart = false
        var startGate: CheckedContinuation<Void, Never>?
        var startEntered: CheckedContinuation<Void, Never>?
        var startEnteredFlag = false

        var holdShutdown = false
        var shutdownGate: CheckedContinuation<Void, Never>?
        var shutdownEntered: CheckedContinuation<Void, Never>?
        var shutdownEnteredFlag = false
        var shutdownCalls = 0

        var holdCreateTab = false
        var createTabGate: CheckedContinuation<Void, Never>?
        var createTabEntered: CheckedContinuation<Void, Never>?
        var createTabEnteredFlag = false
        var createTabAttempts = 0
        var failNextCreateTabCount = 0
        var emitDialogIDDuringCreateTab: UInt64?

        var recordedHistoryDeltas: [(FyreTabID, Int)] = []
        var closedTabIDs: [FyreTabID] = []
    }

    let inner = ProgrammaticMockHost()
    private let gate = Mutex(GateState())

    var openTabs: [FyreTabID] { inner.openTabs }
    var closedTabIDs: [FyreTabID] { gate.withLock { $0.closedTabIDs } }
    var shutdownCallCount: Int { gate.withLock { $0.shutdownCalls } }
    var createTabAttempts: Int { gate.withLock { $0.createTabAttempts } }
    var recordedHistoryDeltas: [(FyreTabID, Int)] { gate.withLock { $0.recordedHistoryDeltas } }
    var recordedDialogResponses: [ProgrammaticMockHost.RecordedDialogResponse] { inner.recordedDialogResponses }

    func blockStart() {
        gate.withLock {
            $0.holdStart = true
            $0.startEnteredFlag = false
        }
    }

    func waitUntilStartEntered() async {
        if gate.withLock({ $0.startEnteredFlag }) { return }
        await withCheckedContinuation { cont in
            let immediate = gate.withLock { s -> Bool in
                if s.startEnteredFlag { return true }
                s.startEntered = cont
                return false
            }
            if immediate { cont.resume() }
        }
    }

    func releaseStart() {
        let cont = gate.withLock { s -> CheckedContinuation<Void, Never>? in
            s.holdStart = false
            let c = s.startGate
            s.startGate = nil
            return c
        }
        cont?.resume()
    }

    func blockShutdown() {
        gate.withLock {
            $0.holdShutdown = true
            $0.shutdownEnteredFlag = false
        }
    }

    func waitUntilShutdownEntered() async {
        if gate.withLock({ $0.shutdownEnteredFlag }) { return }
        await withCheckedContinuation { cont in
            let immediate = gate.withLock { s -> Bool in
                if s.shutdownEnteredFlag { return true }
                s.shutdownEntered = cont
                return false
            }
            if immediate { cont.resume() }
        }
    }

    func releaseShutdown() {
        let cont = gate.withLock { s -> CheckedContinuation<Void, Never>? in
            s.holdShutdown = false
            let c = s.shutdownGate
            s.shutdownGate = nil
            return c
        }
        cont?.resume()
    }

    func blockCreateTab() {
        gate.withLock {
            $0.holdCreateTab = true
            $0.createTabEnteredFlag = false
        }
    }

    func waitUntilCreateTabEntered() async {
        if gate.withLock({ $0.createTabEnteredFlag }) { return }
        await withCheckedContinuation { cont in
            let immediate = gate.withLock { s -> Bool in
                if s.createTabEnteredFlag { return true }
                s.createTabEntered = cont
                return false
            }
            if immediate { cont.resume() }
        }
    }

    func releaseCreateTab() {
        let cont = gate.withLock { s -> CheckedContinuation<Void, Never>? in
            s.holdCreateTab = false
            let c = s.createTabGate
            s.createTabGate = nil
            return c
        }
        cont?.resume()
    }

    func failNextCreateTabs(_ count: Int) {
        gate.withLock { $0.failNextCreateTabCount = count }
    }

    func emitDialogDuringNextCreateTab(requestID: UInt64) {
        gate.withLock { $0.emitDialogIDDuringCreateTab = requestID }
    }

    func start() async throws {
        let shouldHold = gate.withLock { $0.holdStart }
        if shouldHold {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { s -> (CheckedContinuation<Void, Never>?, Bool) in
                    if !s.holdStart { return (nil, true) }
                    s.startGate = cont
                    s.startEnteredFlag = true
                    let e = s.startEntered
                    s.startEntered = nil
                    return (e, false)
                }
                if releaseNow { cont.resume() } else { entered?.resume() }
            }
        }
        try await inner.start()
    }

    func shutdown() async {
        let shouldHold = gate.withLock { s -> Bool in
            s.shutdownCalls += 1
            return s.holdShutdown
        }
        if shouldHold {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { s -> (CheckedContinuation<Void, Never>?, Bool) in
                    if !s.holdShutdown { return (nil, true) }
                    s.shutdownGate = cont
                    s.shutdownEnteredFlag = true
                    let e = s.shutdownEntered
                    s.shutdownEntered = nil
                    return (e, false)
                }
                if releaseNow { cont.resume() } else { entered?.resume() }
            }
        }
        await inner.shutdown()
    }

    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        let (shouldFail, shouldHold, dialogID) = gate.withLock { s -> (Bool, Bool, UInt64?) in
            s.createTabAttempts += 1
            if s.failNextCreateTabCount > 0 {
                s.failNextCreateTabCount -= 1
                return (true, false, nil)
            }
            let d = s.emitDialogIDDuringCreateTab
            s.emitDialogIDDuringCreateTab = nil
            return (false, s.holdCreateTab, d)
        }
        if shouldFail {
            throw SimulatedOpenFailureError.transientFailure
        }

        let tabID = try await inner.createTab(
            initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry
        )
        if let dialogID {
            inner.emitDialog(FyreDialogRequest(id: dialogID, tabID: tabID, kind: .alert(message: "Buffered during open")))
        }
        if shouldHold {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { s -> (CheckedContinuation<Void, Never>?, Bool) in
                    if !s.holdCreateTab { return (nil, true) }
                    s.createTabGate = cont
                    s.createTabEnteredFlag = true
                    let e = s.createTabEntered
                    s.createTabEntered = nil
                    return (e, false)
                }
                if releaseNow { cont.resume() } else { entered?.resume() }
            }
        }
        return tabID
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        gate.withLock { $0.closedTabIDs.append(tabID) }
        await inner.closeTab(tabID, promptUnload: promptUnload)
    }

    func goHistory(tabID: FyreTabID, delta: Int) async {
        gate.withLock { $0.recordedHistoryDeltas.append((tabID, delta)) }
        await inner.goHistory(tabID: tabID, delta: delta)
    }
}

/// Wrapper around `LocalVMLMockHost` that records the steps through the history and optionally holds or fails `createTab` for specific URLs.
private final class RecordingLocalVMLHostWrapper: HostInFront, Sendable {
    private struct GateState: Sendable {
        var recordedHistoryDeltas: [Int] = []
        var recordedReturns: [ProgrammaticMockHost.NavigationAction] = []
        var holdURLPath: String?
        var holdGate: CheckedContinuation<Void, Never>?
        var holdEntered: CheckedContinuation<Void, Never>?
        var holdEnteredFlag = false
        var failFirstCreateTabCount = 0
        var createTabAttempts = 0
        var openTabIDs: [FyreTabID] = []
        var closedTabIDs: [FyreTabID] = []
        var visibilityByTab: [FyreTabID: Bool] = [:]
        var visibilityReportCount = 0
    }

    let inner = LocalVMLMockHost()
    private let gate = Mutex(GateState())

    var recordedHistoryDeltas: [Int] { gate.withLock { $0.recordedHistoryDeltas } }
    var recordedReturns: [ProgrammaticMockHost.NavigationAction] { gate.withLock { $0.recordedReturns } }
    var createTabAttempts: Int { gate.withLock { $0.createTabAttempts } }
    var openTabs: [FyreTabID] { gate.withLock { $0.openTabIDs } }
    var closedTabIDs: [FyreTabID] { gate.withLock { $0.closedTabIDs } }
    var isCreateTabBlocked: Bool { gate.withLock { $0.holdEnteredFlag } }
    /// How often a view said whether its tab is visible.
    var visibilityReportCount: Int { gate.withLock { $0.visibilityReportCount } }
    func visibility(for tabID: FyreTabID) -> Bool? { gate.withLock { $0.visibilityByTab[tabID] } }

    func blockCreateTab(forPath path: String) {
        gate.withLock {
            $0.holdURLPath = path
            $0.holdEnteredFlag = false
        }
    }

    func waitUntilCreateTabBlocked() async {
        if gate.withLock({ $0.holdEnteredFlag }) { return }
        await withCheckedContinuation { cont in
            let immediate = gate.withLock { s -> Bool in
                if s.holdEnteredFlag { return true }
                s.holdEntered = cont
                return false
            }
            if immediate { cont.resume() }
        }
    }

    func releaseBlockedCreateTab() {
        let cont = gate.withLock { s -> CheckedContinuation<Void, Never>? in
            s.holdURLPath = nil
            let c = s.holdGate
            s.holdGate = nil
            return c
        }
        cont?.resume()
    }

    func failFirstCreateTabs(_ count: Int) {
        gate.withLock { $0.failFirstCreateTabCount = count }
    }

    func shutdown() async {
        gate.withLock {
            $0.openTabIDs.removeAll()
            $0.visibilityByTab.removeAll()
        }
        await inner.shutdown()
    }

    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        let (shouldFail, shouldHold) = gate.withLock { s -> (Bool, Bool) in
            s.createTabAttempts += 1
            if s.failFirstCreateTabCount > 0 {
                s.failFirstCreateTabCount -= 1
                return (true, false)
            }
            let hold = (s.holdURLPath != nil && initialURL?.path == s.holdURLPath)
            return (false, hold)
        }
        if shouldFail {
            throw SimulatedOpenFailureError.transientFailure
        }
        if shouldHold {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { s -> (CheckedContinuation<Void, Never>?, Bool) in
                    if s.holdURLPath == nil { return (nil, true) }
                    s.holdGate = cont
                    s.holdEnteredFlag = true
                    let e = s.holdEntered
                    s.holdEntered = nil
                    return (e, false)
                }
                if releaseNow { cont.resume() } else { entered?.resume() }
            }
        }
        let tabID = try await inner.createTab(
            initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry
        )
        gate.withLock { $0.openTabIDs.append(tabID) }
        return tabID
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        gate.withLock {
            $0.openTabIDs.removeAll { $0 == tabID }
            $0.closedTabIDs.append(tabID)
            $0.visibilityByTab.removeValue(forKey: tabID)
        }
        await inner.closeTab(tabID, promptUnload: promptUnload)
    }

    func goHistory(tabID: FyreTabID, delta: Int) async {
        gate.withLock { $0.recordedHistoryDeltas.append(delta) }
        await inner.goHistory(tabID: tabID, delta: delta)
    }

    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {
        gate.withLock { $0.recordedReturns.append(.returnToEntry(key: entryKey, url: url, left: left)) }
        await inner.returnToEntry(tabID: tabID, entryKey: entryKey, url: url, left: left)
    }

    func setVisibility(tabID: FyreTabID, visible: Bool) async {
        gate.withLock {
            $0.visibilityByTab[tabID] = visible
            $0.visibilityReportCount += 1
        }
        await inner.setVisibility(tabID: tabID, visible: visible)
    }
}

@Observable
@MainActor
private final class FyreViewHarnessState {
    var isMounted: Bool = true
    var url: URL?
    var retryButtonFrame: CGRect?

    init(url: URL? = nil) {
        self.url = url
    }
}

private struct FyreViewHarness: View {
    let state: FyreViewHarnessState
    let engine: FyreEngine

    var body: some View {
        if state.isMounted {
            FyreView(url: state.url, engine: engine)
                .onPreferenceChange(FyreStartupRetryFramePreferenceKey.self) { frame in
                    state.retryButtonFrame = frame
                }
        } else {
            SwiftUI.EmptyView()
        }
    }
}

// MARK: - Core, Navigation, Session & View-Lifecycle Suite

@Suite("Core, Navigation, Session & Bridge", .oneAtATime)
@MainActor
struct CoreAndBridgeTests {

    // MARK: - Deep Node Teardown & Indexed NavigationStack Lookup

    @Test("A page of 2,000 levels can be covered, copied and dropped without a stack overflow")
    func deepPage() {
        weak var weakLeaf: FyreNode?

        func coverDeepPage() -> FyreCoveredPage {
            let leaf = FyreNode(id: 2_001, kind: .text, textValue: "Bottom")
            weakLeaf = leaf
            var root = leaf
            for level in stride(from: 2_000, through: 1, by: -1) {
                root = FyreNode(id: FyreNodeID(level), kind: .element, tagName: "VStack", children: [root])
            }
            let copy = root.copy()
            #expect(copy.textContent == "Bottom")
            copy.takeViews(from: root)
            return FyreCoveredPage(entryKey: "home", root: root)
        }

        do {
            let page = coverDeepPage()
            #expect(page.root?.textContent == "Bottom")
        }
        #expect(weakLeaf == nil)
    }

    @Test("The store knows the elements with pages inside, in the order of the document")
    func navigationContainers() throws {
        let store = FyreNodeStore()
        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(id: 10, kind: .element, tagName: "NavigationStack"),
                        FyreSubtreeNode(id: 20, kind: .element, tagName: "TabView"),
                        FyreSubtreeNode(id: 25, kind: .element, tagName: "Text"),
                        FyreSubtreeNode(id: 30, kind: .element, tagName: "NavigationSplitView"),
                    ]
                )
            ]
        )
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: root)])) == .applied)
        #expect(store.navigationContainers.map(\.id) == [10, 20, 30])
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: [.removeNode(nodeID: 20)])) == .applied)
        #expect(store.navigationContainers.map(\.id) == [10, 30])

        let prependedStack = FyreSubtreeNode(id: 5, kind: .element, tagName: "NavigationStack")
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [.insertSubtree(parentID: 2, previousSiblingID: nil, node: prependedStack)]
                )
            ) == .applied
        )
        #expect(store.navigationContainers.map(\.id) == [5, 10, 30])
    }

    // MARK: - Pop Across Skipped History Index

    @Test("A step back over a sheet that a new page has closed leads to the right page, which is still there")
    func popAcrossSkippedHistoryIndexRestoresLiveRoot() async throws {
        let url0 = try #require(URL(string: "https://fyre.local/root"))
        let url1 = try #require(URL(string: "https://fyre.local/sheet"))
        let url2 = try #require(URL(string: "https://fyre.local/detail"))
        let wrapper = RecordingLocalVMLHostWrapper()
        wrapper.inner.registerRoute("/root", vml: "<NavigationStack><VStack><Text>Live Root Screen</Text></VStack></NavigationStack>")
        let engine = FyreEngine(host: wrapper, registry: .standard())
        let session = try await engine.openTab(url: url0)
        #expect(await waitUntil { session.navigation.rootEntry != nil } == true)
        let rootKey = try #require(session.navigation.rootEntry?.id)

        _ = wrapper.inner.loadVML(
            "<NavigationStack><VStack><Text>Sheet Screen</Text></VStack></NavigationStack>",
            into: session.id,
            url: url1,
            presentationHint: .sheet
        )
        #expect(await waitUntil { !session.navigation.modals.isEmpty } == true)
        let sheetKey = try #require(session.navigation.modals.last?.id)

        _ = wrapper.inner.loadVML(
            "<VStack><Text>Detail Screen</Text></VStack>",
            into: session.id,
            url: url2,
            presentationHint: .push
        )
        #expect(await waitUntil { session.navigation.path.count == 1 && session.navigation.modals.isEmpty } == true)
        let detailKey = try #require(session.navigation.path.last?.id)

        // User pops Detail back to Root via SwiftUI path binding, and leaves the page on the sheet, too.
        session.navigation.path = []
        let returnedToLiveRoot = await waitUntil {
            session.navigation.activeCommittedEntryKey == rootKey
                && session.navigation.path.isEmpty
                && session.navigation.modals.isEmpty
                && session.store.root?.textContent.contains("Live Root Screen") == true
        }
        #expect(returnedToLiveRoot == true)
        #expect(wrapper.recordedReturns == [.returnToEntry(key: rootKey, url: url0, left: [detailKey, sheetKey])])
        #expect(wrapper.recordedHistoryDeltas.isEmpty)

        await engine.shutdown()
    }

    // MARK: - FyreView .onDisappear Preserves Session; Permanent Teardown Closes Tab

    #if os(macOS)
    @Test("FyreView(url:engine:) transient .onDisappear preserves ownedSession and sets visibility false; permanent teardown closes tab")
    func fyreViewOnDisappearPreservesOwnedSessionAndPermanentTeardownClosesTab() async throws {
        let wrapper = RecordingLocalVMLHostWrapper()
        wrapper.inner.registerRoute("/page", vml: "<VStack><Text>Stateful Page</Text></VStack>")
        let engine = FyreEngine(host: wrapper, registry: .standard())
        let pageURL = try #require(URL(string: "https://fyre.local/page"))

        let harnessState = FyreViewHarnessState(url: pageURL)
        let window = HostedWindow(
            FyreViewHarness(state: harnessState, engine: engine)
                .frame(width: 420, height: 320),
            size: CGSize(width: 420, height: 320)
        )
        defer { window.close() }

        #expect(await waitUntil { wrapper.openTabs.count == 1 } == true)
        let tabID = try #require(wrapper.openTabs.first)
        // The host has the tab a moment before the engine has its session.
        #expect(await waitUntil { engine.session(for: tabID) != nil } == true)
        let originalSession = try #require(engine.session(for: tabID))
        #expect(await waitUntil { originalSession.store.root?.textContent.contains("Stateful Page") == true } == true)
        #expect(await waitUntil { wrapper.visibilityReportCount == 1 } == true)

        // Mark visible explicitly so we can prove `.onDisappear` actively sends `setVisibility(false)`.
        await wrapper.setVisibility(tabID: tabID, visible: true)
        #expect(wrapper.visibility(for: tabID) == true)

        // 1. Transient disappearance: detach hosting view from window while keeping hosting alive.
        window.window.contentView = NSView()

        let becameInvisible = await waitUntil { wrapper.visibility(for: tabID) == false }
        #expect(becameInvisible == true)
        // Session and host tab MUST remain alive (NOT destroyed on transient .onDisappear).
        #expect(wrapper.openTabs == [tabID])
        #expect(engine.session(for: tabID) === originalSession)
        #expect(wrapper.createTabAttempts == 1)

        // 2. Re-attach hosting view -> same tab & session remain intact with zero reopen.
        let reportsBefore = wrapper.visibilityReportCount
        window.window.contentView = window.hosting
        window.layout()
        #expect(await waitUntil { wrapper.visibilityReportCount > reportsBefore } == true)
        #expect(wrapper.openTabs == [tabID])
        #expect(engine.session(for: tabID) === originalSession)
        #expect(wrapper.createTabAttempts == 1)

        // 3. Permanent view-identity teardown closes the owned tab via OwnedSessionBox.deinit.
        harnessState.isMounted = false
        let closedOnTeardown = await waitUntil {
            wrapper.openTabs.isEmpty && engine.session(for: tabID) == nil
        }
        #expect(closedOnTeardown == true)

        await engine.shutdown()
    }
    #endif

    // MARK: - FyreEngine.shutdown() Synchronization & Serialization

    @Test("FyreEngine.shutdown() sets isStarted false immediately, awaits in-flight start, and serializes concurrent openTab")
    func engineShutdownSetsIsStartedFalseImmediatelyAndSerializesRaces() async throws {
        // Scenario A: shutdown() suspends in host.shutdown(); concurrent openTab() waits and creates a LIVE tab.
        let hostA = GatedTestHost()
        let engineA = FyreEngine(host: hostA, registry: .standard())
        let session1 = try await engineA.openTab()
        #expect(engineA.isStarted == true)

        hostA.blockShutdown()
        let shutdownTaskA = Task { await engineA.shutdown() }
        await hostA.waitUntilShutdownEntered()

        // isStarted must already be false while host.shutdown() is suspended!
        #expect(engineA.isStarted == false)
        #expect(engineA.session(for: session1.id) == nil)

        // Start a concurrent openTab() while shutdown is still suspended.
        let openAttemptsBefore = hostA.createTabAttempts
        let openTask = Task { try await engineA.openTab() }
        await Task.yield()
        await Task.yield()
        #expect(hostA.createTabAttempts == openAttemptsBefore)

        hostA.releaseShutdown()
        await shutdownTaskA.value
        let session2 = try await openTask.value

        #expect(engineA.isStarted == true)
        #expect(engineA.session(for: session2.id) === session2)
        #expect(hostA.openTabs == [session2.id])
        await engineA.shutdown()

        // Scenario B: shutdown() during in-flight start() awaits cancelled startTask before calling host.shutdown().
        let hostB = GatedTestHost()
        hostB.blockStart()
        let engineB = FyreEngine(host: hostB, registry: .standard())

        let startTask = Task { try await engineB.start() }
        await hostB.waitUntilStartEntered()

        let shutdownTaskB = Task { await engineB.shutdown() }
        await Task.yield()
        await Task.yield()
        // host.shutdown() must NOT run until cancelled startTask unwinds!
        #expect(hostB.shutdownCallCount == 0)

        hostB.releaseStart()
        var startCancelled = false
        do {
            try await startTask.value
        } catch is CancellationError {
            startCancelled = true
        }
        await shutdownTaskB.value

        #expect(startCancelled == true)
        #expect(hostB.shutdownCallCount == 1)
        #expect(engineB.isStarted == false)
    }

    // MARK: - FyreTabSession.goHistory Clamping

    @Test("FyreTabSession.goHistory clamps Int.min/Int.max to ±1,024 steps and ignores 0")
    func sessionGoHistoryClampsExtremeDeltas() async throws {
        let host = GatedTestHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        session.goHistory(delta: 0)
        session.goHistory(delta: Int.min)
        session.goHistory(delta: Int.max)
        session.goHistory(delta: -5)

        let delivered = await waitUntil { host.recordedHistoryDeltas.count == 3 }
        #expect(delivered == true)
        #expect(host.recordedHistoryDeltas.map(\.1) == [-1_024, 1_024, -5])

        await engine.shutdown()
    }

    // MARK: - Refcounted Destination Mounting

    @Test("Refcounted registerMountedDestination / unregisterMountedDestination / isDestinationMounted tracks overlapping transitions")
    func refcountedMountedDestinationOwnership() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        #expect(session.hasMountedDestination == false)
        #expect(session.isDestinationMounted("dest-a") == false)

        let observed = ObservationFlag()
        withObservationTracking {
            _ = session.isDestinationMounted("dest-a")
        } onChange: {
            observed.mark()
        }

        // Overlapping double-mount of the same destination ID.
        session.registerMountedDestination("dest-a")
        #expect(observed.value == true)
        session.registerMountedDestination("dest-a")
        #expect(session.isDestinationMounted("dest-a") == true)
        #expect(session.hasMountedDestination == true)

        // First unmount decrements refcount from 2 -> 1; destination remains mounted!
        session.unregisterMountedDestination("dest-a")
        #expect(session.isDestinationMounted("dest-a") == true)
        #expect(session.hasMountedDestination == true)

        // Mount second destination and complete unmount of first destination.
        session.registerMountedDestination("dest-b")
        session.unregisterMountedDestination("dest-a")
        #expect(session.isDestinationMounted("dest-a") == false)
        #expect(session.isDestinationMounted("dest-b") == true)
        #expect(session.hasMountedDestination == true)

        // Unmount last destination -> returns modal ownership to root host.
        session.unregisterMountedDestination("dest-b")
        #expect(session.isDestinationMounted("dest-b") == false)
        #expect(session.hasMountedDestination == false)

        // Extra unregister is a safe no-op.
        session.unregisterMountedDestination("dest-b")
        #expect(session.hasMountedDestination == false)

        await engine.shutdown()
    }

    // MARK: - FyreView Dynamic URL Switch, Mid-Open Cancellation & Retry Recovery

    #if os(macOS)
    @Test("FyreView(url:engine:) handles mid-open URL switch, post-open URL switch, and Retry recovery without permanent spinner")
    func fyreViewDynamicURLSwitchMidOpenCancellationAndRetryRecovery() async throws {
        // Part 1: Mid-open URL switch (urlA blocked -> switch to urlB -> urlA cancels & closes, urlB loads)
        // plus post-open URL switch (urlB -> urlC navigates in place on same tab).
        let wrapper1 = RecordingLocalVMLHostWrapper()
        wrapper1.inner.registerRoute("/page-a", vml: "<VStack><Text>Page A</Text></VStack>")
        wrapper1.inner.registerRoute("/page-b", vml: "<VStack><Text>Page B</Text></VStack>")
        wrapper1.inner.registerRoute("/page-c", vml: "<VStack><Text>Page C</Text></VStack>")
        wrapper1.blockCreateTab(forPath: "/page-a")

        let engine1 = FyreEngine(host: wrapper1, registry: .standard())
        let urlA = try #require(URL(string: "https://fyre.local/page-a"))
        let urlB = try #require(URL(string: "https://fyre.local/page-b"))
        let urlC = try #require(URL(string: "https://fyre.local/page-c"))

        let state1 = FyreViewHarnessState(url: urlA)
        let window1 = HostedWindow(
            FyreViewHarness(state: state1, engine: engine1)
                .frame(width: 420, height: 320),
            size: CGSize(width: 420, height: 320)
        )
        defer {
            wrapper1.releaseBlockedCreateTab()
            window1.close()
        }
        #expect(await waitUntil { wrapper1.isCreateTabBlocked } == true)

        // Switch URL while urlA's openTab is still suspended.
        state1.url = urlB
        #expect(await waitUntil { wrapper1.createTabAttempts == 2 } == true)
        wrapper1.releaseBlockedCreateTab()

        // The tab for urlA opens too late, and is closed again.
        let switchedToB = await waitUntil {
            guard wrapper1.closedTabIDs.count == 1,
                  wrapper1.openTabs.count == 1,
                  let liveTabID = wrapper1.openTabs.first,
                  let session = engine1.session(for: liveTabID)
            else {
                return false
            }
            return wrapper1.inner.currentURL(for: liveTabID) == urlB
                && session.store.root?.textContent.contains("Page B") == true
        }
        #expect(switchedToB == true)
        let tabB = try #require(wrapper1.openTabs.first)

        // Post-open URL switch navigates in place without opening a second tab.
        state1.url = urlC
        let navigatedToC = await waitUntil {
            wrapper1.openTabs == [tabB]
                && wrapper1.inner.currentURL(for: tabB) == urlC
                && engine1.session(for: tabB)?.store.root?.textContent.contains("Page C") == true
        }
        #expect(navigatedToC == true)

        state1.isMounted = false
        #expect(await waitUntil { wrapper1.openTabs.isEmpty } == true)
        await engine1.shutdown()

        // Part 2: Initial createTab failure -> Retry button recovers without permanent spinner.
        let wrapper2 = RecordingLocalVMLHostWrapper()
        wrapper2.inner.registerRoute("/retry-page", vml: "<VStack><Text>Recovered After Retry</Text></VStack>")
        wrapper2.failFirstCreateTabs(1)

        let engine2 = FyreEngine(host: wrapper2, registry: .standard())
        let retryURL = try #require(URL(string: "https://fyre.local/retry-page"))
        let state2 = FyreViewHarnessState(url: retryURL)
        let window2 = HostedWindow(
            FyreViewHarness(state: state2, engine: engine2)
                .frame(width: 420, height: 320),
            size: CGSize(width: 420, height: 320)
        )
        defer { window2.close() }

        let retryFrame = try #require(await waitUntilStill { state2.retryButtonFrame })
        #expect(wrapper2.createTabAttempts == 1)
        #expect(wrapper2.openTabs.isEmpty)
        window2.click(global: retryFrame)

        let recoveredAfterRetry = await waitUntil {
            guard wrapper2.openTabs.count == 1,
                  let liveTab = wrapper2.openTabs.first,
                  let session = engine2.session(for: liveTab)
            else {
                return false
            }
            return session.store.root?.textContent.contains("Recovered After Retry") == true
        }
        #expect(recoveredAfterRetry == true)

        state2.isMounted = false
        let isClosed = await waitUntil { wrapper2.openTabs.isEmpty }
        #expect(isClosed)
        await engine2.shutdown()
    }
    #endif

    // MARK: - Same-ID Resync Geometry, zOrder HitTest, RenderedText & Hidden Tabs

    #if os(macOS)
    @Test("A full copy keeps the nodes and reports new texts, zIndex controls hitTest, and <Text> reports renderedText")
    func sameIDResetGeometryResyncZOrderAndRenderedText() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)

        func makeSameIDDoc(textA: String, textB: String) -> FyreSubtreeNode {
            FyreSubtreeNode(
                id: 1,
                kind: .document,
                children: [
                    FyreSubtreeNode(
                        id: 2,
                        kind: .element,
                        tagName: "VStack",
                        attributes: ["spacing": "12"],
                        children: [
                            FyreSubtreeNode(
                                id: 10,
                                kind: .element,
                                tagName: "Text",
                                attributes: ["id": "label-a"],
                                children: [FyreSubtreeNode(id: 11, kind: .text, textValue: textA)]
                            ),
                            FyreSubtreeNode(
                                id: 20,
                                kind: .element,
                                tagName: "ZStack",
                                children: [
                                    FyreSubtreeNode(
                                        id: 30,
                                        kind: .element,
                                        tagName: "VStack",
                                        attributes: ["style": "frame(width: 120, height: 120).background(.red).zIndex(10)"]
                                    ),
                                    FyreSubtreeNode(
                                        id: 40,
                                        kind: .element,
                                        tagName: "VStack",
                                        attributes: ["style": "frame(width: 120, height: 120).background(.blue).zIndex(1)"]
                                    ),
                                ]
                            ),
                            FyreSubtreeNode(
                                id: 50,
                                kind: .element,
                                tagName: "Text",
                                attributes: ["id": "label-b"],
                                children: [FyreSubtreeNode(id: 51, kind: .text, textValue: textB)]
                            ),
                        ]
                    )
                ]
            )
        }

        host.emitOps(tabID: session.id, ops: [.resetDocument(root: makeSameIDDoc(textA: "Alpha", textB: "Beta"))])
        #expect(await waitUntil { session.store.node(for: 10) != nil } == true)
        let initialNode = try #require(session.store.node(for: 10))

        let window = HostedWindow(
            FyreView(session: session).frame(width: 420, height: 340),
            size: CGSize(width: 420, height: 340)
        )
        defer { window.close() }

        // 1. Verify initial geometry, <Text> renderedText, and zIndex-aware hitTest.
        let initialReady = await waitUntil {
            session.geometry.isRendered(10)
                && session.geometry.renderedText(for: 10) == "Alpha"
                && session.geometry.renderedText(for: 50) == "Beta"
                && session.geometry.layoutBox(for: 30) != nil
                && session.geometry.layoutBox(for: 40) != nil
        }
        #expect(initialReady == true)

        let topRect = try #require(session.geometry.layoutBox(for: 30))
        let hitCenterX = topRect.x + topRect.width / 2.0
        let hitCenterY = topRect.y + topRect.height / 2.0
        // Node 30 (zIndex 10) must win hitTest over overlapping later sibling Node 40 (zIndex 1).
        #expect(session.geometry.hitTest(x: hitCenterX, y: hitCenterY) == 30)

        // 2. A full copy with the same IDs keeps the nodes, so SwiftUI only draws what is new.
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: makeSameIDDoc(textA: "Alpha Resynced", textB: "Beta Resynced"))])
        let resyncedGeometry = await waitUntil {
            session.geometry.isRendered(10)
                && session.geometry.layoutBox(for: 10) != nil
                && session.geometry.renderedText(for: 10) == "Alpha Resynced"
                && session.geometry.renderedText(for: 50) == "Beta Resynced"
        }
        #expect(resyncedGeometry == true)
        #expect(session.store.node(for: 10) === initialNode)
        #expect(session.geometry.layoutBox(for: 30) == topRect)

        await engine.shutdown()
    }

    @Test("New rows leave the places of the other elements in the paint order, which stays that of the page")
    func paintOrderKeepsItsPlaces() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        let places = PaintPlaces()
        session.geometry.onReport { places.hear($0) }
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        func text(_ id: FyreNodeID) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: "Text", attributes: ["verbatim": "\(id)"])
        }
        func stack(_ id: FyreNodeID, _ children: [FyreSubtreeNode]) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: "VStack", children: children)
        }
        let page = stack(2, [text(10), stack(20, [text(30), text(40)]), text(50)])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [page]))])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 800))
        defer { window.close() }

        /// The elements, in the order of the page.
        var ids: [FyreNodeID] = [2, 10, 20, 30, 40, 50]
        func isInOrder() -> Bool {
            let all = places.all
            let known = ids.compactMap { all[$0] }
            return known.count == ids.count && zip(known, known.dropFirst()).allSatisfy(<)
        }
        #expect(await waitUntil { isInOrder() })
        let before = places.all

        // Each new row is the first of the list. Twenty of them are more than fit in the room between two elements.
        for row in 0..<20 {
            let id = FyreNodeID(100 + row)
            host.emitOps(tabID: session.id, ops: [.insertSubtree(parentID: 20, previousSiblingID: nil, node: text(id))])
            ids.insert(id, at: 3)
            #expect(await waitUntil { isInOrder() }, "after \(row + 1) rows: \(places.all)")
            if row == 0 {
                #expect(ids.filter { $0 != id }.allSatisfy { places.all[$0] == before[$0] })
            }
        }

        // A script moves the last text to the front of the list.
        host.emitOps(tabID: session.id, ops: [.removeNode(nodeID: 50), .insertSubtree(parentID: 20, previousSiblingID: nil, node: text(50))])
        ids.removeAll { $0 == 50 }
        ids.insert(50, at: 3)
        #expect(await waitUntil { isInOrder() }, "after the move: \(places.all)")

        // The page comes anew, with the first text at its end.
        let rows = ids[3...].filter { $0 >= 100 }
        let list = stack(20, [text(50)] + rows.map(text) + [text(30), text(40)])
        let anew = FyreSubtreeNode(id: 1, kind: .document, children: [stack(2, [list, text(10)])])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: anew)])
        ids.removeAll { $0 == 10 }
        ids.append(10)
        #expect(await waitUntil { isInOrder() }, "after the page has come anew: \(places.all)")
        await engine.shutdown()
    }

    @Test("The engine learns about a text outside <Text> as it is drawn")
    func renderedTextOutsideText() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let text = FyreSubtreeNode(id: 3, kind: .text, textValue: "\n    Save\n    all\n")
        let button = FyreSubtreeNode(id: 2, kind: .element, tagName: "Button", children: [text])
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [button])),
        ])

        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 420, height: 340))
        defer { window.close() }
        #expect(await waitUntil { session.geometry.renderedText(for: 3) == "Save all" })

        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 3, text: "\n    Save\n    none\n")])
        #expect(await waitUntil { session.geometry.renderedText(for: 3) == "Save none" })

        await engine.shutdown()
    }

    /// SwiftUI still measures the tabs that are not showing, so a new window size reaches them too.
    @Test("A node in a hidden tab stays off screen when the window changes size")
    func hiddenTabStaysOffScreenWhenResized() async throws {
        var measuredWidth: CGFloat = 0
        let registry = FyreElementRegistry.standard()
        registry.registerView("Measured") { _ in
            SwiftUI.Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        let tabs = FyreSubtreeNode(
            id: 2,
            kind: .element,
            tagName: "TabView",
            controlState: .selection(values: ["first"]),
            children: [
                FyreSubtreeNode(
                    id: 3,
                    kind: .element,
                    tagName: "Tab",
                    attributes: ["value": "first", "title": "First"],
                    children: [FyreSubtreeNode(id: 10, kind: .element, tagName: "Measured")]
                ),
                FyreSubtreeNode(
                    id: 4,
                    kind: .element,
                    tagName: "Tab",
                    attributes: ["value": "second", "title": "Second"],
                    children: [FyreSubtreeNode(id: 20, kind: .element, tagName: "Divider")]
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [tabs])),
        ])

        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 420, height: 340))
        defer { window.close() }
        #expect(await waitUntil { session.geometry.isRendered(10) })

        host.emitOps(tabID: session.id, ops: [.setControlState(nodeID: 2, state: .selection(values: ["second"]))])
        #expect(await waitUntil { session.geometry.isRendered(20) && !session.geometry.isRendered(10) })

        let widthBefore = measuredWidth
        window.window.setContentSize(NSSize(width: 620, height: 440))
        #expect(await waitUntil { measuredWidth > widthBefore })
        #expect(session.store.node(for: 10)?.lastReportedIsRendered == false)
        #expect(session.geometry.isRendered(10) == false)

        await engine.shutdown()
    }
    #endif

    // MARK: - Attribute Control Sync, Sequence 0 & UInt64.max Wraparound

    @Test("The page can take an edit back, and the store sanitizes bounds")
    func pageTakesEditBack() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let doc = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 10,
                    kind: .element,
                    tagName: "Toggle",
                    attributes: ["isOn": "true"],
                    controlState: .checked(true)
                ),
                FyreSubtreeNode(
                    id: 11,
                    kind: .element,
                    tagName: "Slider",
                    attributes: ["value": "50", "min": "0", "max": "100", "step": "5"],
                    controlState: .numeric(value: 50, min: 0, max: 100, step: 5)
                ),
                FyreSubtreeNode(
                    id: 12,
                    kind: .element,
                    tagName: "TextField",
                    attributes: ["value": "hello"],
                    controlState: .text(value: "hello", selectionStart: 0, selectionEnd: 5)
                ),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: doc)])
        #expect(await waitUntil { session.store.node(for: 10) != nil } == true)

        let toggle = try #require(session.store.node(for: 10))
        // User optimistically toggles off locally while attribute["isOn"] is still "true".
        session.editControl(10, state: .checked(false))
        #expect(toggle.controlState == .checked(false))
        #expect(toggle.attributeValue(for: "isOn") == "true")

        let syncRevBefore = toggle.serverControlSyncRevision
        // The server rejects the edit.
        host.emitOps(tabID: session.id, ops: [
            .setControlState(nodeID: 10, state: .checked(true), acknowledgedEditRevision: 1),
        ])
        #expect(await waitUntil { toggle.controlState == .checked(true) } == true)
        #expect(toggle.serverControlSyncRevision != syncRevBefore)

        // Invalid numeric step/bounds and invalid text selection bounds are sanitized by FyreNodeStore.
        host.emitOps(tabID: session.id, ops: [
            .setControlState(nodeID: 11, state: .numeric(value: 25, min: 100, max: 10, step: -2)),
            .setControlState(nodeID: 12, state: .text(value: "abc", selectionStart: 10, selectionEnd: 2)),
        ])
        #expect(await waitUntil {
            session.store.node(for: 11)?.controlState == .numeric(value: 25, min: 10, max: 100, step: nil)
                && session.store.node(for: 12)?.controlState == .text(value: "abc", selectionStart: nil, selectionEnd: nil)
        } == true)

        await engine.shutdown()
    }

    @Test("FyreNodeStore.apply rejects sequence 0, handles UInt64.max -> 1 wraparound, and rejects duplicate-ID resetDocument")
    func storeRejectsSequenceZeroHandlesWraparoundAndRejectsDuplicateIDReset() throws {
        let store = FyreNodeStore()
        let root1 = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "V1")]
        )

        // 1. sequence == 0 is rejected unconditionally.
        #expect(
            store.apply(RenderCommit(tabID: 1, sequence: 0, ops: [.resetDocument(root: root1)]))
                == .sequenceGap(expected: 1, received: 0)
        )
        #expect(store.root == nil)
        #expect(store.lastSequence == 0)

        // 2. Apply at UInt64.max, reject 0, accept contiguous wrap to 1.
        #expect(
            store.apply(RenderCommit(tabID: 1, sequence: UInt64.max, ops: [.resetDocument(root: root1)]))
                == .applied
        )
        #expect(store.lastSequence == UInt64.max)

        #expect(
            store.apply(RenderCommit(tabID: 1, sequence: 0, ops: [.setText(nodeID: 2, text: "BadZero")]))
                == .sequenceGap(expected: 1, received: 0)
        )
        #expect(
            store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.setText(nodeID: 2, text: "Wrapped")]))
                == .applied
        )
        #expect(store.lastSequence == 1)
        #expect(store.node(for: 2)?.textValue == "Wrapped")

        // 3. A full copy may skip numbers. After the highest one, only 1 is newer.
        let root2 = FyreSubtreeNode(id: 10, kind: .document, children: [FyreSubtreeNode(id: 11, kind: .text, textValue: "Max")])
        #expect(store.apply(RenderCommit(tabID: 1, sequence: UInt64.max, ops: [.resetDocument(root: root2)])) == .applied)
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: [.resetDocument(root: root1)])) == .ignoredDuplicate)
        #expect(store.root?.id == 10)

        let freshStore = FyreNodeStore()
        #expect(freshStore.apply(RenderCommit(tabID: 1, sequence: UInt64.max, ops: [.resetDocument(root: root2)])) == .applied)
        let root3 = FyreSubtreeNode(id: 20, kind: .document, children: [FyreSubtreeNode(id: 21, kind: .text, textValue: "PostWrap")])
        #expect(freshStore.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: root3)])) == .applied)
        #expect(freshStore.lastSequence == 1)
        #expect(freshStore.node(for: 21)?.textValue == "PostWrap")

        // 4. resetDocument with duplicate node IDs is rejected atomically without clobbering live tree.
        let duplicateDoc = FyreSubtreeNode(
            id: 50,
            kind: .document,
            children: [
                FyreSubtreeNode(id: 51, kind: .element, tagName: "Text"),
                FyreSubtreeNode(id: 51, kind: .element, tagName: "Text"),
            ]
        )
        if case .invalidBatch = freshStore.apply(RenderCommit(tabID: 1, sequence: 2, ops: [.resetDocument(root: duplicateDoc)])) {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for duplicate node IDs in resetDocument")
        }
        #expect(freshStore.lastSequence == 1)
        #expect(freshStore.root?.id == 20)
        #expect(freshStore.node(for: 50) == nil)
    }

    // MARK: - Dropped Dialog Dismissal & Request-ID-Keyed Dialog Promotion

    @Test("Dropped .dialog events on unknown tab, cancelled openTab, and shutdown all receive .dismissed")
    func droppedDialogEventsReceiveDismissedResponses() async throws {
        // 1. Unknown / closed tab dialog event routed by FyreEngine gets .dismissed.
        let host1 = ProgrammaticMockHost()
        let engine1 = FyreEngine(host: host1, registry: .standard())
        try await engine1.start()
        let tempTab = try await host1.createTab(initialURL: nil, geometry: GeometrySnapshot())
        host1.emitDialog(FyreDialogRequest(id: 401, tabID: tempTab, kind: .alert(message: "Orphan")))

        let orphanDismissed = await waitUntil {
            host1.recordedDialogResponses.contains(.init(requestID: 401, response: .dismissed))
        }
        #expect(orphanDismissed == true)
        await engine1.shutdown()

        // 2. Cancelled openTab with buffered dialog responds .dismissed and closes tab.
        let host2 = GatedTestHost()
        let engine2 = FyreEngine(host: host2, registry: .standard())
        try await engine2.start()

        host2.blockCreateTab()
        host2.emitDialogDuringNextCreateTab(requestID: 501)
        let openTask = Task { try await engine2.openTab() }
        await host2.waitUntilCreateTabEntered()
        // Allow delegateBridge to drain `.dialog(501)` into `pendingEventsByTab` before cancelling.
        await Task.yield()
        await Task.yield()

        openTask.cancel()
        host2.releaseCreateTab()
        var caughtCancel = false
        do {
            _ = try await openTask.value
        } catch is CancellationError {
            caughtCancel = true
        }
        #expect(caughtCancel == true)
        let cancelCleaned = await waitUntil {
            host2.openTabs.isEmpty
                && host2.recordedDialogResponses.contains(.init(requestID: 501, response: .dismissed))
        }
        #expect(cancelCleaned == true)
        await engine2.shutdown()

        // 3. engine.shutdown() dismisses active and queued dialogs.
        let host3 = ProgrammaticMockHost()
        let engine3 = FyreEngine(host: host3, registry: .standard())
        let session3 = try await engine3.openTab()
        host3.emitDialog(FyreDialogRequest(id: 601, tabID: session3.id, kind: .alert(message: "A")))
        host3.emitDialog(FyreDialogRequest(id: 602, tabID: session3.id, kind: .confirm(message: "B")))
        #expect(await waitUntil { session3.activeDialog?.id == 601 && session3.pendingDialogCount == 1 } == true)

        await engine3.shutdown()
        #expect(host3.recordedDialogResponses.contains(.init(requestID: 601, response: .dismissed)))
        #expect(host3.recordedDialogResponses.contains(.init(requestID: 602, response: .dismissed)))
    }

    @Test("respondToDialog(requestID:response:) ignores stale D1 dismissal after D2 promotes and pendingDialogCount is @Observable")
    func requestIDKeyedDialogResponsePreventsStaleDismissalOfPromotedDialog() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        session.dialogPromotionDelay = .milliseconds(20)

        let pendingCountChanged = ObservationFlag()
        withObservationTracking {
            _ = session.pendingDialogCount
        } onChange: {
            pendingCountChanged.mark()
        }

        let d1 = FyreDialogRequest(id: 201, tabID: session.id, kind: .alert(message: "Dialog 1"))
        let d2 = FyreDialogRequest(id: 202, tabID: session.id, kind: .prompt(message: "Dialog 2", defaultText: "Init"))
        host.emitDialog(d1)
        host.emitDialog(d2)

        #expect(await waitUntil { session.activeDialog == d1 && session.pendingDialogCount == 1 } == true)
        #expect(pendingCountChanged.value == true)

        // Respond to D1 by ID and wait for D2 to promote.
        session.respondToDialog(requestID: 201, response: .accepted(text: nil))
        #expect(session.activeDialog == nil)
        #expect(await waitUntil { session.activeDialog == d2 && session.pendingDialogCount == 0 } == true)

        // Late SwiftUI dismissal binding for D1 must be ignored and must NOT dismiss promoted D2.
        session.respondToDialog(requestID: 201, response: .dismissed)
        #expect(session.activeDialog == d2)

        // Respond to D2 cleanly.
        session.respondToDialog(requestID: 202, response: .accepted(text: "Confirmed"))
        #expect(session.activeDialog == nil)

        #expect(await waitUntil { host.recordedDialogResponses.count == 2 } == true)
        #expect(host.recordedDialogResponses == [
            .init(requestID: 201, response: .accepted(text: nil)),
            .init(requestID: 202, response: .accepted(text: "Confirmed")),
        ])

        await engine.shutdown()
    }

    // MARK: - StackEntry Identity, Empty entryKey Reuse, Backward Modal & Covered Pages

    @Test("StackEntry identity ignores mutable url/title, empty entryKey reuses existing ID, and backward .committed to sheet trims path")
    func stackEntryIdentityEmptyKeyReuseAndBackwardSheetTrim() throws {
        let urlA = try #require(URL(string: "https://fyre.local/a"))
        let urlB = try #require(URL(string: "https://fyre.local/b"))
        let urlC = try #require(URL(string: "https://fyre.local/c"))

        // 1. StackEntry equality & hashing use only stable `id`.
        let entry1 = NavigationCoordinator.StackEntry(id: "stable-1", entryIndex: 1, url: urlA, title: "Old", presentationHint: .push)
        let entry2 = NavigationCoordinator.StackEntry(id: "stable-1", entryIndex: 1, url: urlB, title: "New", presentationHint: .replace)
        let entryOther = NavigationCoordinator.StackEntry(id: "stable-2", entryIndex: 1, url: urlA, title: "Old", presentationHint: .push)
        #expect(entry1 == entry2)
        #expect(entry1.hashValue == entry2.hashValue)
        #expect(entry1 != entryOther)

        // 2. Empty entryKey reuses matching entryIndex ID on backward traversal and replace.
        let coordinator = NavigationCoordinator()
        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: urlA, title: "A", entryIndex: 0, entryKey: ""),
            currentRoot: nil
        )
        let rootID = try #require(coordinator.rootEntry?.id)
        #expect(!rootID.isEmpty)

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .sameDocumentPush, url: urlB, title: "B", entryIndex: 1, entryKey: "", presentationHint: .push),
            currentRoot: nil
        )
        let pushedID = try #require(coordinator.path.last?.id)
        #expect(pushedID != rootID)

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .sameDocumentTraverse, url: urlA, title: "A", entryIndex: 0, entryKey: ""),
            currentRoot: nil
        )
        #expect(coordinator.path.isEmpty)
        #expect(coordinator.rootEntry?.id == rootID)

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .sameDocumentReplace, url: urlC, title: "C", entryIndex: 0, entryKey: ""),
            currentRoot: nil
        )
        #expect(coordinator.rootEntry?.id == rootID)
        #expect(coordinator.rootEntry?.url == urlC)
        #expect(coordinator.rootEntry?.title == "C")

        // 3. Backward .committed returning to an earlier .sheet trims newer path entries first.
        let modalCoord = NavigationCoordinator()
        modalCoord.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: urlA, entryIndex: 0, entryKey: "k0"),
            currentRoot: nil
        )
        modalCoord.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: urlB, entryIndex: 1, entryKey: "k1", presentationHint: .sheet),
            currentRoot: nil
        )
        modalCoord.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: urlC, entryIndex: 2, entryKey: "k2", presentationHint: .push),
            currentRoot: nil
        )
        #expect(modalCoord.path.map(\.id) == ["k2"])
        #expect(modalCoord.modals.isEmpty)

        modalCoord.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: urlB, entryIndex: 1, entryKey: "k1", presentationHint: .sheet),
            currentRoot: nil
        )
        #expect(modalCoord.path.isEmpty)
        #expect(modalCoord.modals.last?.id == "k1")
        #expect(modalCoord.currentEntryIndex == 1)
    }

    @Test("A copy that repairs a page is still the same page, and a new page without an event is shown when the navigation fails")
    func repairedPageAndNewPageWithoutEvent() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let url0 = try #require(URL(string: "https://fyre.local/p0"))
        let url1 = try #require(URL(string: "https://fyre.local/p1"))
        let url2 = try #require(URL(string: "https://fyre.local/p2"))
        let badURL = try #require(URL(string: "https://fyre.local/broken"))

        // 1. Load initial page 0 ("Pre-Gap").
        let preGapRoot = FyreSubtreeNode(id: 1, kind: .document, children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "Pre-Gap")])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: preGapRoot)], sequence: 1)
        host.emitNavigation(FyreNavigationEvent(tabID: session.id, kind: .committed, url: url0, entryIndex: 0, entryKey: "k0"))
        #expect(await waitUntil { session.navigation.rootEntry?.id == "k0" } == true)

        // Trigger sequence gap -> the tab waits for a copy.
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 2, text: "Skipped")], sequence: 5)
        #expect(await waitUntil { host.resyncRequestCount == 1 } == true)

        // The copy arrives. Its root has the same number, so the user is still on this page.
        let resyncRoot = FyreSubtreeNode(id: 1, kind: .document, children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "Post-Resync")])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: resyncRoot)], sequence: 6)
        #expect(await waitUntil { session.store.lastSequence == 6 } == true)

        #expect(session.navigation.coveredPageCount == 0)

        // A push covers the page as it is now.
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .sameDocumentPush, url: url1, entryIndex: 1, entryKey: "k1", presentationHint: .push
        ))
        #expect(await waitUntil { session.navigation.path.last?.id == "k1" } == true)
        #expect(session.navigation.coveredPage(for: "k0")?.root?.textContent == "Post-Resync")

        // 2. A new page comes, but then the navigation fails instead of an event. The new page is what the engine shows.
        let page1Root = FyreSubtreeNode(id: 20, kind: .document, children: [FyreSubtreeNode(id: 21, kind: .text, textValue: "Before-Failure")])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: page1Root)], sequence: 7)
        #expect(await waitUntil { session.store.lastSequence == 7 } == true)
        host.emitNavigationFailure(tabID: session.id, url: badURL, errorDescription: "500 Server Error")
        #expect(await waitUntil { session.lastNavigationError == "500 Server Error" } == true)

        #expect(session.navigation.coveredPage(for: "k1") == nil)

        // The next push covers it.
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 21, text: "After-Failure")], sequence: 8)
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .sameDocumentPush, url: url2, entryIndex: 2, entryKey: "k2", presentationHint: .push
        ))
        #expect(await waitUntil { session.navigation.path.last?.id == "k2" } == true)
        #expect(session.navigation.coveredPage(for: "k1")?.root?.textContent == "After-Failure")

        await engine.shutdown()
    }

    // MARK: - Ordered Profile & Memory Pressure Maintenance Queue

    @Test("FyreEngine.setClientProfile and handleMemoryPressure deliver to host in strict FIFO order")
    func engineProfileAndMemoryPressureExecuteFIFO() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        try await engine.start()

        let light = FyreClientProfile(target: .macos, osVersion: "27.0", colorScheme: .light)
        let dark = FyreClientProfile(target: .macos, osVersion: "27.0", colorScheme: .dark, reducedMotion: true)
        var darkHighContrast = dark
        darkHighContrast.contrast = .increased

        engine.setClientProfile(light)
        engine.handleMemoryPressure(.warning)
        engine.setClientProfile(dark)
        engine.handleMemoryPressure(.critical)
        engine.setClientProfile(darkHighContrast)

        let delivered = await waitUntil {
            host.clientProfileHistory.count == 3 && host.memoryPressureEvents.count == 2
        }
        #expect(delivered == true)
        #expect(host.clientProfileHistory.map(\.profile) == [light, dark, darkHighContrast])
        #expect(host.memoryPressureEvents == [.warning, .critical])

        await engine.shutdown()
    }

    @Test("Live engine.setClientProfile renegotiates color-scheme, orientation, contrast, locale, and timezone")
    func renegotiatesOnRuntimeProfileChanges() async throws {
        let host = LocalVMLMockHost()
        let url = try #require(URL(string: "https://fyre.local/device"))
        let lastRenderedHeader = Mutex<String?>(nil)
        let page: @Sendable (FyreAcceptHeader) -> String = { accept in
            let escaped = accept.rawHeader
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
            return #"<Text id="accept-raw">\#(escaped)</Text>"#
        }

        host.registerDynamicRoute("/device") { request in
            lastRenderedHeader.withLock { $0 = request.accept.rawHeader }
            return .vml(page(request.accept))
        }
        host.onClientProfileChanged { host, tabID, profile in
            guard tabID != 0 else { return }
            let accept = FyreAcceptHeader(profile)
            let shouldReload = lastRenderedHeader.withLock { current -> Bool in
                guard current != accept.rawHeader else { return false }
                current = accept.rawHeader
                return true
            }
            guard shouldReload else { return }
            host.loadVML(page(accept), into: tabID, url: url, presentationHint: .replace)
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil })
        #expect(session.debugDiagnostics.isEmpty, "Unexpected diagnostics: \(session.debugDiagnostics.map(\.message))")

        let initialHeader = try #require(host.lastRequestAcceptHeader(for: session.id))
        #expect(initialHeader.hasPrefix("text/swiftui+vml; target="))

        var updated = session.clientProfile
        updated.colorScheme = (updated.colorScheme == .dark) ? .light : .dark
        updated.orientation = (updated.orientation == .portrait) ? .landscape : .portrait
        updated.contrast = .increased
        updated.locale = "fr-FR"
        updated.timeZone = "Europe/Paris"

        engine.setClientProfile(updated)

        #expect(await waitUntil {
            session.store.root?.descendant(withID: "accept-raw")?.textContent.contains("locale=fr-FR") == true
        })
        let refreshedHeader = try #require(session.store.root?.descendant(withID: "accept-raw")?.textContent)
        #expect(refreshedHeader.contains("color-scheme=\(updated.colorScheme.rawValue)"))
        #expect(refreshedHeader.contains("orientation=\(updated.orientation.rawValue)"))
        #expect(refreshedHeader.contains("contrast=increased"))
        #expect(refreshedHeader.contains("locale=fr-FR"))
        #expect(refreshedHeader.contains(#"tz="Europe/Paris""#))
        #expect(session.clientProfile.acceptHeaderValue.contains(#"tz="Europe/Paris""#))
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }

    /// A server can make another page for each profile, so the same one again could bring a new page and lose what the user has typed.
    @Test("The engine only hears of the profile of a tab when it is another one")
    func sameProfileOfTab() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        let count = host.clientProfileHistory.count
        let first = session.clientProfile
        var other = first
        other.colorScheme = first.colorScheme == .dark ? .light : .dark
        var third = first
        third.contrast = first.contrast == .increased ? .standard : .increased

        for profile in [first, other, other, first, first, third] { session.setClientProfile(profile) }
        #expect(await waitUntil { host.clientProfileHistory.dropFirst(count).last?.profile == third })
        #expect(host.clientProfileHistory.dropFirst(count) == [
            .init(tabID: session.id, profile: other),
            .init(tabID: session.id, profile: first),
            .init(tabID: session.id, profile: third),
        ])
        await engine.shutdown()
    }

    // MARK: - Live ScrollView Geometry Reporting

    #if os(macOS)
    @Test("Live ScrollView reports content/viewport scroll geometry into GeometrySnapshot")
    func liveScrollViewReportsGeometryMetrics() async throws {
        let host = LocalVMLMockHost()
        var rows = ""
        for i in 1...20 {
            rows += #"<Text style="frame(maxWidth: .infinity, height: 50)">Row \#(i)</Text>"#
        }
        host.registerRoute(
            "/scroll",
            vml: #"<ScrollView id="live-scroll"><VStack spacing="8">\#(rows)</VStack></ScrollView>"#
        )

        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/scroll"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        @MainActor
        func findElement(id explicitID: String, in node: FyreNode) -> FyreNode? {
            if node.explicitID == explicitID { return node }
            for child in node.children {
                if let found = findElement(id: explicitID, in: child) { return found }
            }
            return nil
        }
        let root = try #require(session.store.root)
        let scrollNode = try #require(findElement(id: "live-scroll", in: root))

        let window = HostedWindow(
            FyreView(session: session)
                .frame(width: 320, height: 200),
            size: CGSize(width: 320, height: 200)
        )
        defer { window.close() }

        let gotScrollMetrics = await waitUntil {
            guard let metrics = session.geometry.scrollPosition(for: scrollNode.id) else {
                return false
            }
            return metrics.viewportHeight > 0 && metrics.contentHeight > metrics.viewportHeight
        }
        #expect(gotScrollMetrics == true)

        let metrics = try #require(session.geometry.scrollPosition(for: scrollNode.id))
        #expect(metrics.viewportWidth > 0)
        #expect(metrics.viewportHeight > 0)
        #expect(metrics.contentHeight > metrics.viewportHeight)
        #expect(metrics.offsetX.isFinite)
        #expect(metrics.offsetY.isFinite)

        await engine.shutdown()
    }
    #endif
}
