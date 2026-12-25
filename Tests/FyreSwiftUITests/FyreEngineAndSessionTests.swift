import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

// MARK: - Test Doubles & Helpers

private struct EngineMockCapability: FyreCapabilityProvider {
    let capabilityID: String
}

private final class AtomicCounter: Sendable {
    private let value = Mutex<Int>(0)

    func increment() -> Int {
        value.withLock { current in
            current += 1
            return current
        }
    }

    var current: Int {
        value.withLock { $0 }
    }
}

/// Async mock host with controllable suspension gates for testing startup coalescing
/// and mid-flight `openTab` cancellation / shutdown cleanup.
private final class SlowAsyncMockHost: FyreEngineHost, Sendable {
    private struct GateState: Sendable {
        var startCalls: Int = 0
        var startGate: CheckedContinuation<Void, Never>?
        var startEntered: CheckedContinuation<Void, Never>?
        var startWaitingCount: Int = 0
        var releaseStartImmediately: Bool = true

        var createTabGate: CheckedContinuation<Void, Never>?
        var createTabEntered: CheckedContinuation<Void, Never>?
        var holdCreateTab: Bool = false
        var closedTabIDs: [FyreTabID] = []

        var failsStart: Bool = false
        var onRegisterCapability: (@MainActor @Sendable () -> Void)?
    }

    private let inner = ProgrammaticMockHost()
    private let gate = Mutex<GateState>(GateState())

    var delegate: (any FyreHostDelegate)? {
        get { inner.delegate }
        set { inner.delegate = newValue }
    }

    var startCallCount: Int { gate.withLock { $0.startCalls } }
    var openTabs: [FyreTabID] { inner.openTabs }
    var capabilityIDs: Set<String> { Set(inner.registeredCapabilities.keys) }
    var closedTabIDs: [FyreTabID] { gate.withLock { $0.closedTabIDs } }
    var clientProfileHistory: [ProgrammaticMockHost.RecordedClientProfile] { inner.clientProfileHistory }

    func failStart() {
        gate.withLock { $0.failsStart = true }
    }

    /// Runs `body` while the host hears of the first capability.
    func onRegisterCapability(_ body: @escaping @MainActor @Sendable () -> Void) {
        gate.withLock { $0.onRegisterCapability = body }
    }

    func blockStart() {
        gate.withLock { $0.releaseStartImmediately = false }
    }

    func waitUntilStartEntered() async {
        let alreadyEntered = gate.withLock { $0.startWaitingCount > 0 }
        if alreadyEntered { return }
        await withCheckedContinuation { cont in
            let resumeNow = gate.withLock { state -> Bool in
                if state.startWaitingCount > 0 {
                    return true
                }
                state.startEntered = cont
                return false
            }
            if resumeNow {
                cont.resume()
            }
        }
    }

    func releaseStart() {
        let cont = gate.withLock { state -> CheckedContinuation<Void, Never>? in
            state.releaseStartImmediately = true
            let c = state.startGate
            state.startGate = nil
            return c
        }
        cont?.resume()
    }

    func blockCreateTab() {
        gate.withLock { $0.holdCreateTab = true }
    }

    func waitUntilCreateTabEntered() async {
        let alreadyEntered = gate.withLock { $0.createTabGate != nil }
        if alreadyEntered { return }
        await withCheckedContinuation { cont in
            let resumeNow = gate.withLock { state -> Bool in
                if state.createTabGate != nil {
                    return true
                }
                state.createTabEntered = cont
                return false
            }
            if resumeNow {
                cont.resume()
            }
        }
    }

    func releaseCreateTab() {
        let cont = gate.withLock { state -> CheckedContinuation<Void, Never>? in
            state.holdCreateTab = false
            let c = state.createTabGate
            state.createTabGate = nil
            return c
        }
        cont?.resume()
    }

    func start() async throws {
        let shouldWait = gate.withLock { state -> Bool in
            state.startCalls += 1
            if state.releaseStartImmediately {
                return false
            }
            state.startWaitingCount += 1
            return true
        }
        if shouldWait {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { state -> (CheckedContinuation<Void, Never>?, Bool) in
                    if state.releaseStartImmediately {
                        return (nil, true)
                    }
                    state.startGate = cont
                    let e = state.startEntered
                    state.startEntered = nil
                    return (e, false)
                }
                if releaseNow {
                    cont.resume()
                } else {
                    entered?.resume()
                }
            }
        }
        if gate.withLock({ $0.failsStart }) { throw FyreHostBridgeError.hostShutDown }
        try await inner.start()
    }

    func shutdown() async {
        await inner.shutdown()
    }

    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        let shouldHold = gate.withLock { $0.holdCreateTab }
        if shouldHold {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let (entered, releaseNow) = gate.withLock { state -> (CheckedContinuation<Void, Never>?, Bool) in
                    if !state.holdCreateTab {
                        return (nil, true)
                    }
                    state.createTabGate = cont
                    let e = state.createTabEntered
                    state.createTabEntered = nil
                    return (e, false)
                }
                if releaseNow {
                    cont.resume()
                } else {
                    entered?.resume()
                }
            }
        }
        return try await inner.createTab(
            initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry
        )
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        gate.withLock { $0.closedTabIDs.append(tabID) }
        await inner.closeTab(tabID, promptUnload: promptUnload)
    }

    func navigate(tabID: FyreTabID, url: URL) async { await inner.navigate(tabID: tabID, url: url) }
    func reload(tabID: FyreTabID) async { await inner.reload(tabID: tabID) }
    func retry(tabID: FyreTabID, isFromUser: Bool) async { await inner.retry(tabID: tabID, isFromUser: isFromUser) }
    func goHistory(tabID: FyreTabID, delta: Int) async { await inner.goHistory(tabID: tabID, delta: delta) }
    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {
        await inner.returnToEntry(tabID: tabID, entryKey: entryKey, url: url, left: left)
    }
    func forgetEntry(tabID: FyreTabID, entryKey: String) async { await inner.forgetEntry(tabID: tabID, entryKey: entryKey) }
    func requestResync(tabID: FyreTabID) async { await inner.requestResync(tabID: tabID) }
    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async { await inner.dispatchInput(tabID: tabID, event: event) }
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async { await inner.respondToDialog(requestID: requestID, response: response) }
    func respondToCall(id: UInt64, response: FyreCallResponse) async { await inner.respondToCall(id: id, response: response) }
    func respondToFile(id: UInt64, destination: URL?) async { await inner.respondToFile(id: id, destination: destination) }
    func retryFile(id: UInt64) async { await inner.retryFile(id: id) }
    func notifyLayoutUpdated(tabID: FyreTabID) async { await inner.notifyLayoutUpdated(tabID: tabID) }
    func setVisibility(tabID: FyreTabID, visible: Bool) async { await inner.setVisibility(tabID: tabID, visible: visible) }
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async { await inner.setViewport(tabID: tabID, metrics: metrics) }
    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async { await inner.setClientProfile(profile, tabID: tabID) }
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async { await inner.setCSSEnv(tabID: tabID, env: env) }
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async { await inner.notifyMemoryPressure(level) }
    func flushStorage() async { await inner.flushStorage() }
    func registerCapability(_ provider: any FyreCapabilityProvider) async {
        await gate.withLock { $0.onRegisterCapability.take() }?()
        await inner.registerCapability(provider)
    }
    func unregisterCapability(id: String) async { await inner.unregisterCapability(id: id) }
}

@MainActor
private struct WeakLifecycleRefs {
    weak var engine: FyreEngine?
    weak var session: FyreTabSession?
    weak var store: FyreNodeStore?
    weak var rootNode: FyreNode?
}

@MainActor
private func findNode(withElementID elementID: String, in node: FyreNode) -> FyreNode? {
    if node.kind == .element && node.attributeValue(for: "id") == elementID {
        return node
    }
    for child in node.children {
        if let match = findNode(withElementID: elementID, in: child) {
            return match
        }
    }
    return nil
}

private func findSubtreeElement(withElementID elementID: String, in node: FyreSubtreeNode) -> FyreSubtreeNode? {
    if node.kind == .element && node.attributes["id"] == elementID {
        return node
    }
    for child in node.children {
        if let match = findSubtreeElement(withElementID: elementID, in: child) {
            return match
        }
    }
    return nil
}

@Suite("FyreEngine, FyreTabSession & LocalVML Integration Tests", .oneAtATime)
@MainActor
struct FyreEngineAndSessionTests {
    // MARK: - FyreEngine Lifecycle

    @Test("FyreEngine.start() is idempotent, and the host hears of every capability that comes or goes")
    func engineStartIsIdempotentAndForwardsRegistryCapabilities() async throws {
        let host = ProgrammaticMockHost()
        let registry = FyreElementRegistry()
        registry.registerCapability(EngineMockCapability(capabilityID: "clipboard"))
        registry.registerCapability(EngineMockCapability(capabilityID: "haptics"))

        let engine = FyreEngine(host: host, registry: registry)
        #expect(engine.isStarted == false)
        #expect(host.isStarted == false)

        try await engine.start()
        #expect(engine.isStarted == true)
        #expect(host.isStarted == true)
        #expect(Set(host.registeredCapabilities.keys) == ["clipboard", "haptics"])

        registry.registerCapability(EngineMockCapability(capabilityID: "camera"))
        registry.unregisterCapability(id: "haptics")
        #expect(await waitUntil { Set(host.registeredCapabilities.keys) == ["clipboard", "camera"] })

        // The last change wins.
        registry.registerCapability(EngineMockCapability(capabilityID: "haptics"))
        registry.unregisterCapability(id: "haptics")
        registry.registerCapability(EngineMockCapability(capabilityID: "share"))
        #expect(await waitUntil { host.registeredCapabilities["share"] != nil })
        #expect(host.registeredCapabilities["haptics"] == nil)

        try await engine.start()
        #expect(engine.isStarted == true)

        await engine.shutdown()
    }

    @Test("The host also hears of a capability that comes or goes while the engine starts")
    func capabilitiesThatChangeDuringStart() async throws {
        let host = SlowAsyncMockHost()
        let registry = FyreElementRegistry()
        registry.registerCapability(EngineMockCapability(capabilityID: "clipboard"))
        host.onRegisterCapability {
            registry.unregisterCapability(id: "clipboard")
            registry.registerCapability(EngineMockCapability(capabilityID: "camera"))
        }

        let engine = FyreEngine(host: host, registry: registry)
        try await engine.start()
        #expect(await waitUntil { host.capabilityIDs == ["camera"] })

        await engine.shutdown()
    }

    @Test("Engines that share a registry hear of the same capabilities, until they shut down")
    func enginesThatShareARegistry() async throws {
        let registry = FyreElementRegistry()
        let hosts = [ProgrammaticMockHost(), ProgrammaticMockHost()]
        let engines = hosts.map { FyreEngine(host: $0, registry: registry) }
        for engine in engines { try await engine.start() }

        registry.registerCapability(EngineMockCapability(capabilityID: "camera"))
        #expect(await waitUntil { hosts.allSatisfy { $0.registeredCapabilities["camera"] != nil } })

        await engines[0].shutdown()
        registry.registerCapability(EngineMockCapability(capabilityID: "haptics"))
        #expect(await waitUntil { hosts[1].registeredCapabilities["haptics"] != nil })
        #expect(hosts[0].registeredCapabilities.isEmpty)

        await engines[1].shutdown()
    }

    @Test("Views can be registered after a start() that failed, unless another engine uses the registry")
    func registeringViewsAfterAFailedStart() async throws {
        let registry = FyreElementRegistry()
        let failingHost = SlowAsyncMockHost()
        failingHost.failStart()
        let failing = FyreEngine(host: failingHost, registry: registry)

        await #expect(throws: FyreHostBridgeError.self) { try await failing.start() }
        registry.registerView("Early") { _ in SwiftUI.Text("") }
        #expect(registry.hasView(for: "Early"))

        let running = FyreEngine(host: ProgrammaticMockHost(), registry: registry)
        try await running.start()
        await #expect(throws: FyreHostBridgeError.self) { try await failing.start() }
        registry.registerView("Late") { _ in SwiftUI.Text("") }
        #expect(!registry.hasView(for: "Late"))

        await running.shutdown()
    }

    @Test("FyreEngine.openTab(url:) auto-starts engine and creates 1 FyreTabSession per open tab")
    func engineOpenTabAutoStartsAndCreatesOneSessionPerTab() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())

        let url1 = try #require(URL(string: "https://fyre.local/one"))
        let url2 = try #require(URL(string: "https://fyre.local/two"))

        let session1 = try await engine.openTab(url: url1)
        let session2 = try await engine.openTab(url: url2)

        #expect(engine.isStarted == true)
        #expect(session1.id != session2.id)
        #expect(session1 !== session2)
        #expect(engine.session(for: session1.id) === session1)
        #expect(engine.session(for: session2.id) === session2)
        #expect(host.openTabs == [session1.id, session2.id])
        #expect(host.initialURL(for: session1.id) == url1)
        #expect(host.initialURL(for: session2.id) == url2)
        #expect(host.geometrySnapshot(for: session1.id) === session1.geometry)
        #expect(host.geometrySnapshot(for: session2.id) === session2.geometry)

        await engine.shutdown()
    }

    @Test("FyreEngine.closeTab(_:) removes only the targeted tab from engine and host")
    func engineCloseTabRemovesSessionAndClosesHostTab() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())

        let session1 = try await engine.openTab()
        let session2 = try await engine.openTab()

        await engine.closeTab(session1)

        #expect(engine.session(for: session1.id) == nil)
        #expect(engine.session(for: session2.id) === session2)
        #expect(host.openTabs == [session2.id])

        await engine.shutdown()
    }

    @Test("FyreEngine.shutdown() closes all tabs, clears modifierParser cache, and shuts down host")
    func engineShutdownClosesAllTabsClearsCacheAndShutsDownHost() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())

        let session1 = try await engine.openTab()
        let session2 = try await engine.openTab()
        _ = engine.modifierParser.parse("padding(12).opacity(0.8)")
        #expect(engine.modifierParser.cacheCount == 1)

        await engine.shutdown()

        #expect(engine.isStarted == false)
        #expect(engine.session(for: session1.id) == nil)
        #expect(engine.session(for: session2.id) == nil)
        #expect(engine.modifierParser.cacheCount == 0)
        #expect(host.isShutdown == true)
        #expect(host.isStarted == false)
        #expect(host.openTabs.isEmpty)
    }

    // MARK: - Commit Delivery & Sequence-Gap Resync

    @Test("Commits flow FIFO from ProgrammaticMockHost through FyreEngine and FyreTabSession into FyreNodeStore")
    func commitDeliveryFromProgrammaticMockHostToStore() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "Text",
                    children: [FyreSubtreeNode(id: 3, kind: .text, textValue: "Step 1")]
                ),
            ]
        )

        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 3, text: "Step 2")])
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 3, text: "Step 3")])

        let delivered = await waitUntil { session.store.lastSequence == 3 }
        #expect(delivered == true)
        #expect(session.store.nodeCount == 3)
        #expect(session.store.node(for: 3)?.textValue == "Step 3")

        await engine.shutdown()
    }

    @Test("Sequence gap automatically invokes host.requestResync(tabID:) and recovers on resetDocument")
    func sequenceGapTriggersAutomaticHostRequestResync() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let initialRoot = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 2, kind: .element, tagName: "Text", children: [
                FyreSubtreeNode(id: 3, kind: .text, textValue: "Healthy"),
            ])]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: initialRoot)], sequence: 1)
        let initialReady = await waitUntil { session.store.lastSequence == 1 }
        #expect(initialReady == true)

        // Emit sequence 5 (skipping 2..4) -> triggers sequence gap & automatic requestResync.
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 3, text: "Gap")], sequence: 5)

        let resynced = await waitUntil { host.resyncRequestCount == 1 }
        #expect(resynced == true)
        #expect(session.store.lastSequence == 1)
        #expect(session.store.node(for: 3)?.textValue == "Healthy")
        #expect(session.debugDiagnostics.contains { $0.category == "bridge" })

        // Host responds with a full resetDocument at sequence 6 -> recovers cleanly.
        let recoveredRoot = FyreSubtreeNode(
            id: 10,
            kind: .document,
            children: [FyreSubtreeNode(id: 11, kind: .element, tagName: "Text", children: [
                FyreSubtreeNode(id: 12, kind: .text, textValue: "Resynced"),
            ])]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: recoveredRoot)], sequence: 6)
        let recoveredReady = await waitUntil { session.store.lastSequence == 6 }
        #expect(recoveredReady == true)
        #expect(session.store.node(for: 12)?.textValue == "Resynced")

        await engine.shutdown()
    }

    @Test("A full copy with the same root is the same page, and one with another root is a new page")
    func rootTellsWhichPageItIs() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        func page(_ id: FyreNodeID, _ text: String) -> RenderOp {
            let text = FyreSubtreeNode(id: id + 1, kind: .text, textValue: text)
            return .resetDocument(root: FyreSubtreeNode(id: id, kind: .document, children: [text]))
        }
        func navigation(_ kind: FyreNavigationKind, to index: Int) -> FyreNavigationEvent {
            let url = URL(string: "https://app.example/\(index)")!
            return FyreNavigationEvent(tabID: session.id, kind: kind, url: url, entryIndex: index, entryKey: "page \(index)")
        }
        host.emitOps(tabID: session.id, ops: [page(1, "One")], sequence: 1)
        host.emitNavigation(navigation(.committed, to: 0))
        #expect(await waitUntil { session.navigation.rootEntry?.id == "page 0" })
        let files = session.pageFiles

        // Nobody has asked for this copy.
        host.emitOps(tabID: session.id, ops: [page(1, "One again")], sequence: 2)
        #expect(await waitUntil { session.store.lastSequence == 2 })
        #expect(session.pageFiles === files)

        // The user goes on to another page while the tab waits for a copy of the first one.
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: 2, text: "Too early")], sequence: 4)
        host.emitOps(tabID: session.id, ops: [page(10, "Two")], sequence: 5)
        host.emitNavigation(navigation(.committed, to: 1))
        #expect(await waitUntil { session.navigation.path.last?.id == "page 1" })
        #expect(session.pageFiles !== files)
        #expect(session.navigation.coveredPage(for: "page 0")?.root.textContent == "One again")
        await engine.shutdown()
    }

    @Test("While the tab waits for a copy, a failed navigation and a broken copy lead to no other request")
    func oneGapLeadsToOneRequest() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        func receive(_ sequence: UInt64, _ op: RenderOp) {
            session.receiveCommit(RenderCommit(tabID: session.id, sequence: sequence, ops: [op]))
        }
        func page(_ text: String, textID: FyreNodeID = 2) -> RenderOp {
            let text = FyreSubtreeNode(id: textID, kind: .text, textValue: text)
            return .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [text]))
        }

        receive(1, page("Old"))
        receive(3, .setText(nodeID: 2, text: "After the gap"))
        session.receiveNavigationFailure(url: try #require(URL(string: "https://fyre.local/")), errorDescription: "Offline")
        receive(4, .setText(nodeID: 2, text: "After the failure"))
        receive(5, page("Its text has the number of its document", textID: 1))
        #expect(session.store.node(for: 2)?.textValue == "Old")
        receive(6, page("Copy"))
        #expect(session.store.node(for: 2)?.textValue == "Copy")

        await engine.closeTab(session)
        #expect(host.resyncRequestCount == 1)
        await engine.shutdown()
    }

    // MARK: - Trusted Input Dispatches

    @Test("FyreTabSession dispatches activate and all editControl variants accurately to host")
    func sessionDispatchesActivateAndAllControlStateEdits() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(id: 10, kind: .element, tagName: "Button"),
                FyreSubtreeNode(id: 11, kind: .element, tagName: "TextField"),
                FyreSubtreeNode(id: 12, kind: .element, tagName: "Toggle"),
                FyreSubtreeNode(id: 13, kind: .element, tagName: "Slider"),
                FyreSubtreeNode(id: 14, kind: .element, tagName: "Picker"),
                FyreSubtreeNode(id: 15, kind: .element, tagName: "DatePicker"),
                FyreSubtreeNode(id: 16, kind: .element, tagName: "MultiDatePicker"),
                FyreSubtreeNode(id: 17, kind: .element, tagName: "ColorPicker"),
            ]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.nodeCount == 9 } == true)

        let textState = FyreControlState.text(value: "Hello", selectionStart: 5, selectionEnd: 5)
        let checkedState = FyreControlState.checked(true)
        let numericState = FyreControlState.numeric(value: 75.5, min: 0, max: 100, step: 0.5)
        let selectionState = FyreControlState.selection(values: ["swift", "elixir"])
        let dateState = FyreControlState.date(iso8601: "2026-12-09T12:00:00Z")
        let multiDateState = FyreControlState.multiDate(iso8601Values: ["2026-12-09", "2026-12-10"])
        let colorState = FyreControlState.color(cssValue: "#007AFF")

        session.activate(10)
        session.editControl(11, state: textState)
        session.editControl(12, state: checkedState)
        session.editControl(13, state: numericState)
        session.editControl(14, state: selectionState)
        session.editControl(15, state: dateState)
        session.editControl(16, state: multiDateState)
        session.editControl(17, state: colorState)

        // Optimistic mirrors update synchronously on the live FyreNodes.
        #expect(session.store.node(for: 11)?.controlState == textState)
        #expect(session.store.node(for: 12)?.controlState == checkedState)
        #expect(session.store.node(for: 13)?.controlState == numericState)
        #expect(session.store.node(for: 14)?.controlState == selectionState)
        #expect(session.store.node(for: 15)?.controlState == dateState)
        #expect(session.store.node(for: 16)?.controlState == multiDateState)
        #expect(session.store.node(for: 17)?.controlState == colorState)

        #expect(await waitUntil { host.recordedInputs.count == 8 } == true)
        let recordedEvents = Set(host.recordedInputs.map { String(describing: $0) })
        #expect(recordedEvents.count == 8)
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .activate(nodeID: 10))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 11, state: textState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 12, state: checkedState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 13, state: numericState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 14, state: selectionState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 15, state: dateState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 16, state: multiDateState, editRevision: 1))))
        #expect(host.recordedInputs.contains(.init(tabID: session.id, event: .editControl(nodeID: 17, state: colorState, editRevision: 1))))

        await engine.shutdown()
    }

    @Test("FyreTabSession dispatches key, IME, focus, and hover events accurately to host")
    func sessionDispatchesKeyIMEFocusAndHover() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        session.dispatchKey(20, key: "Enter", code: "Enter", isDown: true, modifiers: [.command, .shift])
        session.dispatchKey(nil, key: "Escape", code: "Escape", isDown: false, modifiers: [])
        session.dispatchIME(20, phase: .start, text: "")
        session.dispatchIME(20, phase: .update, text: "にほん")
        session.dispatchIME(20, phase: .end, text: "日本")
        session.setFocus(20)
        session.setFocus(nil)
        session.setHover(20, isHovering: true)
        session.setHover(20, isHovering: false)

        #expect(await waitUntil { host.recordedInputs.count == 9 } == true)

        let events = host.recordedInputs.map(\.event)
        #expect(events.contains(.key(nodeID: 20, key: "Enter", code: "Enter", isDown: true, modifiers: [.command, .shift])))
        #expect(events.contains(.key(nodeID: nil, key: "Escape", code: "Escape", isDown: false, modifiers: [])))
        #expect(events.contains(.ime(nodeID: 20, phase: .start, text: "")))
        #expect(events.contains(.ime(nodeID: 20, phase: .update, text: "にほん")))
        #expect(events.contains(.ime(nodeID: 20, phase: .end, text: "日本")))
        #expect(events.contains(.focus(nodeID: 20)))
        #expect(events.contains(.focus(nodeID: nil)))
        #expect(events.contains(.hover(nodeID: 20, isHovering: true)))
        #expect(events.contains(.hover(nodeID: 20, isHovering: false)))

        await engine.shutdown()
    }

    @Test("dispatchCustomEvent safely JSON-encodes quotes, newlines, and Unicode and rejects invalid payloads")
    func sessionDispatchesCustomEventWithJSONDictionarySpecialCharacters() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let detail: [String: Any] = [
            "quote": #"She said "hello""#,
            "multiline": "line1\nline2\t\\slash",
            "unicode": "Fyre 🔥 café 日本語",
            "count": 42,
            "flag": true,
        ]
        session.dispatchCustomEvent(30, name: "customPayload", detail: detail)

        #expect(await waitUntil { host.recordedInputs.count == 1 } == true)

        let recorded = try #require(host.recordedInputs.first)
        #expect(recorded.tabID == session.id)
        if case let .customEvent(nodeID, name, detailJSON, _) = recorded.event {
            #expect(nodeID == 30)
            #expect(name == "customPayload")
            let jsonString = try #require(detailJSON)
            let decoded = try JSONSerialization.jsonObject(with: Data(jsonString.utf8)) as? [String: Any]
            let dict = try #require(decoded)
            #expect(dict["quote"] as? String == #"She said "hello""#)
            #expect(dict["multiline"] as? String == "line1\nline2\t\\slash")
            #expect(dict["unicode"] as? String == "Fyre 🔥 café 日本語")
            #expect(dict["count"] as? Int == 42)
            #expect(dict["flag"] as? Bool == true)
        } else {
            Issue.record("Expected .customEvent input")
        }

        // Non-JSON-serializable payload records a diagnostic and does not dispatch to host.
        session.dispatchCustomEvent(30, name: "invalidPayload", detail: ["bad": Date()])
        #expect(session.debugDiagnostics.contains { $0.category == "event" })
        await Task.yield()
        #expect(host.recordedInputs.count == 1)

        await engine.shutdown()
    }

    @Test("NodeAttributeReference presentationBinding dispatches upward dismiss/change CustomEvents without mutating DOM attributes locally")
    func sessionUnidirectionalPresentationReferenceDispatchesOnlyCustomEvents() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 5, kind: .element, tagName: "VStack", attributes: ["showAlert": "true"])]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.node(for: 5) != nil } == true)

        let node = try #require(session.store.node(for: 5))
        let binding = NodeAttributeReference<Bool>(attributeName: "showAlert")
            .presentationBinding(node: node, session: session)

        #expect(binding.wrappedValue == true)
        binding.wrappedValue = false
        // Strictly unidirectional: local DOM attribute MUST NOT be mutated!
        #expect(node.attributeValue(for: "showAlert") == "true")

        #expect(await waitUntil { host.recordedInputs.count == 1 } == true)
        let events = host.recordedInputs.map(\.event)
        #expect(events == [.customEvent(
            nodeID: 5,
            name: "dismiss",
            detailJSON: #"{"attribute":"showAlert","value":false}"#,
            isFromUser: true
        )])

        await engine.shutdown()
    }

    // MARK: - Navigation, Dialogs, Preferences, Coalescing & Memory Pressure

    @Test("Session navigation commands forward to host and navigation failure clears on next success")
    func sessionNavigationActionsAndNavigationFailureHandling() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        let targetURL = try #require(URL(string: "https://fyre.local/settings"))

        session.navigate(to: targetURL)
        session.reload()
        session.goBack()
        session.goForward()

        #expect(await waitUntil { host.recordedNavigations.count == 4 } == true)
        let actions = host.recordedNavigations.map(\.action)
        #expect(actions.contains(.navigate(url: targetURL)))
        #expect(actions.contains(.reload))
        #expect(actions.contains(.goBack))
        #expect(actions.contains(.goForward))

        host.emitNavigationFailure(tabID: session.id, url: targetURL, errorDescription: "Network offline")
        #expect(await waitUntil { session.lastNavigationError == "Network offline" } == true)
        #expect(session.debugDiagnostics.contains { $0.category == "navigation" })

        host.emitNavigation(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: targetURL, title: "Settings", entryIndex: 0, entryKey: "k0")
        )
        #expect(await waitUntil { session.navigation.rootEntry?.id == "k0" } == true)
        #expect(session.lastNavigationError == nil)

        await engine.shutdown()
    }

    @Test("Dialog flow for alert, confirm, and prompt sets activeDialog and records responses on host")
    func sessionDialogFlowForAlertConfirmAndPrompt() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        // 1. Alert -> accepted
        let alertReq = FyreDialogRequest(id: 1, tabID: session.id, kind: .alert(message: "Saved!"))
        host.emitDialog(alertReq)
        #expect(await waitUntil { session.activeDialog == alertReq } == true)
        session.respondToDialog(.accepted(text: nil))
        #expect(session.activeDialog == nil)

        // 2. Confirm -> dismissed
        let confirmReq = FyreDialogRequest(id: 2, tabID: session.id, kind: .confirm(message: "Delete?"))
        host.emitDialog(confirmReq)
        #expect(await waitUntil { session.activeDialog == confirmReq } == true)
        session.respondToDialog(.dismissed)
        #expect(session.activeDialog == nil)

        // 3. Prompt -> accepted with text
        let promptReq = FyreDialogRequest(id: 3, tabID: session.id, kind: .prompt(message: "Name?", defaultText: "Ada"))
        host.emitDialog(promptReq)
        #expect(await waitUntil { session.activeDialog == promptReq } == true)
        session.respondToDialog(.accepted(text: "Grace"))
        #expect(session.activeDialog == nil)

        // Responding with no active dialog is a safe no-op.
        session.respondToDialog(.dismissed)

        #expect(await waitUntil { host.recordedDialogResponses.count == 3 } == true)
        #expect(host.recordedDialogResponses.contains(.init(requestID: 1, response: .accepted(text: nil))))
        #expect(host.recordedDialogResponses.contains(.init(requestID: 2, response: .dismissed)))
        #expect(host.recordedDialogResponses.contains(.init(requestID: 3, response: .accepted(text: "Grace"))))

        await engine.shutdown()
    }

    @Test("Viewport, visibility, CSS env forward to host and burst notifyLayoutUpdated calls coalesce")
    func sessionViewportVisibilityCSSEnvAndCoalescedLayoutUpdates() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let viewport = FyreViewportMetrics(width: 393, height: 852, scaleFactor: 3, refreshRateHz: 120)
        let cssEnv = FyreCSSEnv(safeAreaTop: 59, safeAreaRight: 0, safeAreaBottom: 34, safeAreaLeft: 0, keyboardHeight: 280)

        session.setViewport(viewport)
        session.setVisibility(false)
        session.setCSSEnv(cssEnv)

        #expect(session.geometry.viewport() == viewport)

        // Rapid burst of 10 layout updates in one turn coalesces into 1 host notification.
        for _ in 0..<10 {
            session.notifyLayoutUpdated()
        }

        let synced = await waitUntil {
            host.viewport(for: session.id) == viewport
                && host.visibility(for: session.id) == false
                && host.cssEnv(for: session.id) == cssEnv
                && host.layoutUpdateCount >= 1
        }
        #expect(synced == true)
        // Give extra yields to confirm no duplicate layout update arrives.
        await Task.yield()
        await Task.yield()
        #expect(host.layoutUpdateCount == 1)

        await engine.shutdown()
    }

    @Test("setClientProfile and handleMemoryPressure propagate to host, clear modifier cache, and drop covered pages")
    func engineSetClientProfileAndMemoryPressureHandling() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        // Populate modifier cache and covered pages.
        _ = engine.modifierParser.parse("font(.title).padding(16)")
        #expect(engine.modifierParser.cacheCount == 1)

        let url1 = try #require(URL(string: "https://fyre.local/a"))
        let url2 = try #require(URL(string: "https://fyre.local/b"))
        session.navigation.handleNavigationEvent(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: url1, entryIndex: 0, entryKey: "a"),
            currentRoot: nil
        )
        session.navigation.handleNavigationEvent(
            FyreNavigationEvent(tabID: session.id, kind: .sameDocumentPush, url: url2, entryIndex: 1, entryKey: "b"),
            currentRoot: FyreNode(id: 1, kind: .document)
        )
        #expect(session.navigation.coveredPageCount == 1)

        let dark = FyreClientProfile(target: .macos, osVersion: "27.0", colorScheme: .dark, reducedMotion: true)
        engine.setClientProfile(dark)
        engine.handleMemoryPressure(.critical)

        #expect(engine.modifierParser.cacheCount == 0)
        #expect(session.navigation.coveredPageCount == 0)

        let hostUpdated = await waitUntil {
            host.clientProfileHistory.contains(.init(tabID: session.id, profile: dark)) && host.memoryPressureEvents == [.critical]
        }
        #expect(hostUpdated == true)

        await engine.shutdown()
    }

    @Test("Debug diagnostics ring buffer caps at 20 newest entries and clears on clearDiagnostics()")
    func sessionDiagnosticsRingBufferCapsAt20AndClears() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        for index in 1...25 {
            session.recordDiagnostic("Event #\(index)", category: "test")
        }

        #expect(session.debugDiagnostics.count == 20)
        #expect(session.debugDiagnostics.first?.message == "Event #6")
        #expect(session.debugDiagnostics.last?.message == "Event #25")

        session.clearDiagnostics()
        #expect(session.debugDiagnostics.isEmpty)

        await engine.shutdown()
    }

    // MARK: - Unidirectional NodeAttributeReference Integration with ProgrammaticMockHost

    @Test("NodeAttributeReference<Bool> dispatches upward CustomEvent without local DOM attribute mutation")
    func nodeAttributeReferenceBoolIntegrationWithProgrammaticMockHost() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 42, kind: .element, tagName: "VStack")]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.node(for: 42) != nil } == true)

        let node = try #require(session.store.node(for: 42))
        let ref = NodeAttributeReference<Bool>(attributeName: "showDeleteAlert")
        let swiftUIBinding = ref.presentationBinding(node: node, session: session)

        #expect(swiftUIBinding.wrappedValue == false)

        swiftUIBinding.wrappedValue = true
        // Strictly unidirectional: local DOM attribute remains untouched until host commits.
        #expect(node.explicitBool(for: "showDeleteAlert") != true)
        #expect(swiftUIBinding.wrappedValue == false)

        // Simulate authoritative host commit turning showDeleteAlert on, then user dismisses.
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: 42, name: "showDeleteAlert", value: "true")])
        #expect(await waitUntil { node.explicitBool(for: "showDeleteAlert") == true } == true)
        #expect(swiftUIBinding.wrappedValue == true)

        swiftUIBinding.wrappedValue = false
        #expect(node.explicitBool(for: "showDeleteAlert") == true)

        #expect(await waitUntil { host.recordedInputs.count == 2 } == true)
        let events = host.recordedInputs.map(\.event)
        #expect(events.contains(.customEvent(
            nodeID: 42,
            name: "change",
            detailJSON: #"{"attribute":"showDeleteAlert","value":true}"#,
            isFromUser: true
        )))
        #expect(events.contains(.customEvent(
            nodeID: 42,
            name: "dismiss",
            detailJSON: #"{"attribute":"showDeleteAlert","value":false}"#,
            isFromUser: true
        )))

        await engine.shutdown()
    }

    @Test("NodeAttributeReference<String>, <String?>, <Double>, and <Int> dispatch standard input/change CustomEvents without mutating DOM attributes")
    func nodeAttributeReferenceStringOptionalDoubleIntIntegration() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let root = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 50, kind: .element, tagName: "VStack", attributes: ["selectedItemID": "item-9"])]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.node(for: 50) != nil } == true)

        let node = try #require(session.store.node(for: 50))

        let strBinding = NodeAttributeReference<String>(attributeName: "searchQuery").inputBinding(node: node, session: session)
        strBinding.wrappedValue = #"hello "fyre""#
        #expect(node.attributeValue(for: "searchQuery") == nil)

        let optStrBinding = NodeAttributeReference<String?>(attributeName: "selectedItemID").changeBinding(node: node, session: session)
        #expect(optStrBinding.wrappedValue == "item-9")
        optStrBinding.wrappedValue = nil
        #expect(node.attributeValue(for: "selectedItemID") == "item-9")

        let doubleBinding = NodeAttributeReference<Double>(attributeName: "zoomLevel").changeBinding(node: node, session: session)
        doubleBinding.wrappedValue = 2.5
        #expect(node.attributeValue(for: "zoomLevel") == nil)

        let intBinding = NodeAttributeReference<Int>(attributeName: "selectedTabIndex").changeBinding(node: node, session: session)
        intBinding.wrappedValue = 3
        #expect(node.attributeValue(for: "selectedTabIndex") == nil)

        #expect(await waitUntil { host.recordedInputs.count == 4 } == true)
        let events = host.recordedInputs.map(\.event)

        #expect(events.contains(.customEvent(
            nodeID: 50,
            name: "input",
            detailJSON: #"{"attribute":"searchQuery","value":"hello \"fyre\""}"#,
            isFromUser: true
        )))
        #expect(events.contains(.customEvent(
            nodeID: 50,
            name: "change",
            detailJSON: #"{"attribute":"selectedItemID","value":null}"#,
            isFromUser: true
        )))
        #expect(events.contains(.customEvent(
            nodeID: 50,
            name: "change",
            detailJSON: #"{"attribute":"zoomLevel","value":2.5}"#,
            isFromUser: true
        )))
        #expect(events.contains(.customEvent(
            nodeID: 50,
            name: "change",
            detailJSON: #"{"attribute":"selectedTabIndex","value":3}"#,
            isFromUser: true
        )))

        await engine.shutdown()
    }

    // MARK: - LocalVMLMockHost End-to-End Integration

    @Test("LocalVMLMockHost + FyreEngine parses strict VML document with controls, styles, and NavigationStack")
    func localVMLMockHostEndToEndDOMAndStyleParsing() async throws {
        let host = LocalVMLMockHost()
        let vml = """
        <NavigationStack id="mainNav">
          <VStack spacing="12" navigationTitle="Profile Form">
            <Text id="headline" style="font(.largeTitle).bold().padding(12)">Welcome</Text>
            <TextField id="nameField" value="Ada" />
            <Toggle id="notifyToggle" isOn="true" />
            <Slider id="volumeSlider" value="50" min="0" max="100" step="5" />
            <Picker id="langPicker" selection="swift" />
          </VStack>
        </NavigationStack>
        """
        host.registerRoute("/form", vml: vml)

        let engine = FyreEngine(host: host, registry: .standard())
        let formURL = try #require(URL(string: "https://fyre.local/form"))
        let session = try await engine.openTab(url: formURL)

        let root = try #require(session.store.root)
        #expect(session.navigation.rootEntry?.url == formURL)
        #expect(session.navigation.rootEntry?.title == "Profile Form")
        #expect(session.navigation.path.isEmpty)

        let navStack = try #require(findNode(withElementID: "mainNav", in: root))
        #expect(navStack.tagName == "NavigationStack")
        #expect(engine.registry.hasView(for: navStack.tagName))

        let headline = try #require(findNode(withElementID: "headline", in: root))
        #expect(headline.tagName == "Text")
        #expect(headline.textContent == "Welcome")
        let styleString = try #require(headline.style)
        let parsedStyle = engine.modifierParser.parse(styleString)
        #expect(parsedStyle.modifiers.map(\.name) == ["font", "bold", "padding"])

        let nameField = try #require(findNode(withElementID: "nameField", in: root))
        #expect(nameField.controlState == .text(value: "Ada", selectionStart: nil, selectionEnd: nil))

        let toggle = try #require(findNode(withElementID: "notifyToggle", in: root))
        #expect(toggle.controlState == .checked(true))
        #expect(toggle.interactionStates.contains(.checked))

        #if !os(tvOS)
        let slider = try #require(findNode(withElementID: "volumeSlider", in: root))
        #expect(slider.controlState == .numeric(value: 50, min: 0, max: 100, step: 5))
        #endif

        let picker = try #require(findNode(withElementID: "langPicker", in: root))
        #expect(picker.controlState == .selection(values: ["swift"]))

        await engine.shutdown()
    }

    @Test("LocalVMLMockHost editControl round-trip commits update FyreNode.controlState and survive resync")
    func localVMLMockHostEditControlRoundTripUpdatesStore() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute(
            "/controls",
            vml: """
            <VStack>
              <TextField id="email" value="ada@example.com" />
              <Toggle id="darkMode" isOn="false" />
              <Slider id="brightness" value="25" min="0" max="100" step="1" />
              <Picker id="theme" selection="light" />
            </VStack>
            """
        )

        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/controls"))
        let session = try await engine.openTab(url: url)

        let root = try #require(session.store.root)
        let email = try #require(findNode(withElementID: "email", in: root))
        let toggle = try #require(findNode(withElementID: "darkMode", in: root))
        let slider = try #require(findNode(withElementID: "brightness", in: root))
        let picker = try #require(findNode(withElementID: "theme", in: root))

        let startSeq = session.store.lastSequence
        let newEmailState = FyreControlState.text(value: "grace@example.com", selectionStart: 17, selectionEnd: 17)
        let newToggleState = FyreControlState.checked(true)
        let newSliderState = FyreControlState.numeric(value: 80, min: 0, max: 100, step: 1)
        let newPickerState = FyreControlState.selection(values: ["dark"])

        session.editControl(email.id, state: newEmailState)
        session.editControl(toggle.id, state: newToggleState)
        session.editControl(slider.id, state: newSliderState)
        session.editControl(picker.id, state: newPickerState)

        // LocalVMLMockHost emits 4 reflected .setControlState commits.
        let reflected = await waitUntil { session.store.lastSequence >= startSeq + 4 }
        #expect(reflected == true)

        // Full resync verifies the host's authoritative tree retained all 4 edits.
        let preResyncSeq = session.store.lastSequence
        await host.requestResync(tabID: session.id)
        #expect(await waitUntil { session.store.lastSequence >= preResyncSeq + 1 } == true)

        let resyncedRoot = try #require(session.store.root)
        #expect(findNode(withElementID: "email", in: resyncedRoot)?.controlState == newEmailState)
        #expect(findNode(withElementID: "darkMode", in: resyncedRoot)?.controlState == newToggleState)
        #expect(findNode(withElementID: "brightness", in: resyncedRoot)?.controlState == newSliderState)
        #expect(findNode(withElementID: "theme", in: resyncedRoot)?.controlState == newPickerState)

        await engine.shutdown()
    }

    @Test("LocalVMLMockHost multi-screen navigation keeps covered pages and goBack restores history")
    func localVMLMockHostMultiScreenNavigationGoBackAndCoveredPages() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/home", vml: #"<NavigationStack><VStack navigationTitle="Home"><Text id="screen">Home Screen</Text></VStack></NavigationStack>"#)
        host.registerRoute("/details", vml: #"<NavigationStack><VStack navigationTitle="Details"><Text id="screen">Details Screen</Text></VStack></NavigationStack>"#)
        host.registerRoute("/settings", vml: #"<NavigationStack><VStack navigationTitle="Settings"><Text id="screen">Settings Screen</Text></VStack></NavigationStack>"#)

        let homeURL = try #require(URL(string: "https://fyre.local/home"))
        let detailsURL = try #require(URL(string: "https://fyre.local/details"))
        let settingsURL = try #require(URL(string: "https://fyre.local/settings"))

        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab(url: homeURL)

        let homeKey = try #require(session.navigation.rootEntry?.id)
        #expect(session.navigation.rootEntry?.title == "Home")
        #expect(session.navigation.path.isEmpty)
        #expect(try #require(session.store.root).textContent == "Home Screen")

        // Navigate Home -> Details
        session.navigate(to: detailsURL)
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)
        let detailsKey = try #require(session.navigation.path.last?.id)
        #expect(session.navigation.path.last?.title == "Details")
        #expect(try #require(session.store.root).textContent == "Details Screen")
        #expect(session.navigation.coveredPage(for: homeKey)?.root.textContent == "Home Screen")

        // Navigate Details -> Settings
        session.navigate(to: settingsURL)
        #expect(await waitUntil { session.navigation.path.count == 2 } == true)
        let settingsKey = try #require(session.navigation.path.last?.id)
        #expect(session.navigation.path.last?.title == "Settings")
        #expect(try #require(session.store.root).textContent == "Settings Screen")
        #expect(session.navigation.coveredPage(for: detailsKey)?.root.textContent == "Details Screen")

        // goBack: Settings -> Details
        session.goBack()
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)
        #expect(session.navigation.path.last?.id == detailsKey)
        #expect(try #require(session.store.root).textContent == "Details Screen")
        #expect(session.navigation.coveredPage(for: settingsKey)?.root.textContent == "Settings Screen")

        // goBack: Details -> Home
        session.goBack()
        #expect(await waitUntil { session.navigation.path.isEmpty } == true)
        #expect(session.navigation.rootEntry?.id == homeKey)
        #expect(try #require(session.store.root).textContent == "Home Screen")

        await engine.shutdown()
    }

    @Test("LocalVMLMockHost interactive onInput handler pushes live commit mutations to live FyreNode")
    func localVMLMockHostInteractiveOnInputLiveCommit() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute(
            "/counter",
            vml: """
            <VStack>
              <Text id="count">0</Text>
              <Button id="increment">Increment</Button>
            </VStack>
            """
        )

        let counter = AtomicCounter()
        host.onInput { localHost, tabID, event in
            guard case let .activate(nodeID) = event,
                  let currentRoot = localHost.currentRoot(for: tabID),
                  let button = findSubtreeElement(withElementID: "increment", in: currentRoot),
                  button.id == nodeID,
                  let countEl = findSubtreeElement(withElementID: "count", in: currentRoot),
                  let textLeaf = countEl.children.first(where: { $0.kind == .text })
            else {
                return
            }
            let nextValue = counter.increment()
            localHost.emitOps(tabID: tabID, ops: [
                .setText(nodeID: textLeaf.id, text: "\(nextValue)"),
                .setAttribute(nodeID: countEl.id, name: "dataCount", value: "\(nextValue)"),
            ])
        }

        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/counter"))
        let session = try await engine.openTab(url: url)

        let root = try #require(session.store.root)
        let incButton = try #require(findNode(withElementID: "increment", in: root))
        let countText = try #require(findNode(withElementID: "count", in: root))
        #expect(countText.textContent == "0")

        session.activate(incButton.id)
        #expect(await waitUntil { countText.textContent == "1" } == true)
        #expect(countText.attributeValue(for: "dataCount") == "1")

        session.activate(incButton.id)
        #expect(await waitUntil { countText.textContent == "2" } == true)
        #expect(countText.attributeValue(for: "dataCount") == "2")

        await engine.shutdown()
    }

    @Test("FyreEngine, FyreTabSession, FyreNodeStore, and FyreNode release cleanly with zero retain cycles on teardown")
    func engineAndSessionTeardownHasZeroLeaks() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/a", vml: #"<VStack navigationTitle="A"><Text>Screen A</Text></VStack>"#)
        host.registerRoute("/b", vml: #"<VStack navigationTitle="B"><Text>Screen B</Text></VStack>"#)

        let refs = try await runTeardownLifecycle(host: host)

        // Allow any trailing MainActor hop to drain cleanly before verifying deallocation.
        let released = await waitUntil {
            refs.engine == nil && refs.session == nil && refs.store == nil && refs.rootNode == nil
        }

        #expect(released == true)
        #expect(refs.engine == nil)
        #expect(refs.session == nil)
        #expect(refs.store == nil)
        #expect(refs.rootNode == nil)
        #expect(host.delegate == nil)
    }

    private func runTeardownLifecycle(host: LocalVMLMockHost) async throws -> WeakLifecycleRefs {
        let engine = FyreEngine(host: host, registry: .standard())
        let urlA = try #require(URL(string: "https://fyre.local/a"))
        let urlB = try #require(URL(string: "https://fyre.local/b"))

        let session = try await engine.openTab(url: urlA)
        _ = host.loadVML(#"<VStack navigationTitle="B"><Text>Screen B</Text></VStack>"#, into: session.id, url: urlB)
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)

        let refs = WeakLifecycleRefs(
            engine: engine,
            session: session,
            store: session.store,
            rootNode: session.store.root
        )

        #expect(refs.engine != nil)
        #expect(refs.session != nil)
        #expect(refs.store != nil)
        #expect(refs.rootNode != nil)

        await engine.shutdown()
        return refs
    }

    @Test("SwiftUI lays out styled VML screens (Form, ScrollView, chained modifiers) without _viewListCount recursion crash")
    func swiftUIRendererLaysOutStyledVMLWithoutStackOverflow() async throws {
        let host = LocalVMLMockHost()
        let styledVML = """
        <VStack spacing="16" style="padding(24).frame(maxWidth: 480).background(.background, in: .rect(cornerRadius: 12, style: .continuous))">
            <Text style="font(.title).bold().monospacedDigit()">42</Text>
            <Form style="formStyle(.grouped)">
                <Section>
                    <Text template="header">Settings</Text>
                    <Button style="buttonStyle(.borderedProminent).controlSize(.large)">
                        <Text>Increment</Text>
                    </Button>
                    <Toggle isOn="true"><Text>Enabled</Text></Toggle>
                </Section>
            </Form>
        </VStack>
        """
        host.registerRoute("/render-test", vml: styledVML)

        let engine = FyreEngine(host: host, registry: .standard())
        let url = try #require(URL(string: "https://fyre.local/render-test"))
        let session = try await engine.openTab(url: url)
        #expect(await waitUntil { session.store.root != nil } == true)

        await expectMatch(FyreView(session: session), size: CGSize(width: 600, height: 400)) {
            SwiftUI.VStack(spacing: 16) {
                SwiftUI.Text("42").font(.title).bold().monospacedDigit()
                SwiftUI.Form {
                    SwiftUI.Section {
                        SwiftUI.Button("Increment") {}
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        SwiftUI.Toggle("Enabled", isOn: .constant(true))
                    } header: {
                        SwiftUI.Text("Settings")
                    }
                }
                .formStyle(.grouped)
            }
            .padding(24)
            .frame(maxWidth: 480)
            .background(.background, in: .rect(cornerRadius: 12, style: .continuous))
        }

        await engine.shutdown()
    }

    #if os(macOS)
    @Test("NavigationStack push destination and sheet inherit full FyreSession environment inside NavigationSplitView")
    func navigationStackDestinationAndSheetInheritEnvironment() async throws {
        let host = LocalVMLMockHost()
        let rootVML = """
        <NavigationStack id="nav-env-test">
            <VStack><Text>Root</Text></VStack>
        </NavigationStack>
        """
        let detailVML = """
        <NavigationStack id="nav-env-test">
            <VStack style="padding(16)"><Text style="font(.title).bold()">Detail #1</Text></VStack>
        </NavigationStack>
        """
        let sheetVML = """
        <NavigationStack id="nav-env-test">
            <VStack style="padding(16)"><Text>Sheet</Text></VStack>
        </NavigationStack>
        """
        host.registerRoute("/root", vml: rootVML)

        let engine = FyreEngine(host: host, registry: .standard())
        let rootURL = try #require(URL(string: "https://fyre.local/root"))
        let detailURL = try #require(URL(string: "https://fyre.local/detail/1"))
        let sheetURL = try #require(URL(string: "https://fyre.local/sheet"))
        let session = try await engine.openTab(url: rootURL)
        #expect(await waitUntil { session.store.root != nil } == true)

        // Push Detail #1 onto NavigationStack
        _ = host.loadVML(detailVML, into: session.id, url: detailURL, presentationHint: .push)
        #expect(await waitUntil { session.navigation.path.count == 1 } == true)

        let size = CGSize(width: 800, height: 500)
        let splitView = SwiftUI.NavigationSplitView {
            SwiftUI.Text("Sidebar")
        } detail: {
            FyreView(session: session)
        }
        await expectMatch(splitView, size: size) {
            SwiftUI.NavigationSplitView {
                SwiftUI.Text("Sidebar")
            } detail: {
                SwiftUI.NavigationStack(path: .constant([1])) {
                    SwiftUI.Text("Root")
                        .navigationDestination(for: Int.self) { _ in
                            SwiftUI.VStack {
                                SwiftUI.Text("Detail #1").font(.title).bold()
                            }
                            .padding(16)
                        }
                }
            }
        }

        // Present Sheet on top of Detail #1
        _ = host.loadVML(sheetVML, into: session.id, url: sheetURL, presentationHint: .sheet)
        #expect(await waitUntil { session.navigation.activeSheet != nil } == true)

        // A sheet is a window of its own, which expectMatch does not see. It first has the colors of the Mac, and then
        // those of its parent. So a page that misses this change only fails in the mode that the Mac is not in.
        for colorScheme in [ColorScheme.light, .dark] {
            let expectedDrawing = await drawingOfSheet(
                over: SwiftUI.Color.clear.sheet(isPresented: .constant(true)) {
                    SwiftUI.NavigationStack {
                        SwiftUI.VStack {
                            SwiftUI.Text("Sheet")
                        }
                        .padding(16)
                    }
                },
                size: size,
                colorScheme: colorScheme
            )
            let expectedSheet = try #require(expectedDrawing)
            let sheet = await drawingOfSheet(
                over: FyreView(session: session),
                size: size,
                colorScheme: colorScheme,
                expected: expectedSheet
            )
            #expect(sheet?.looksLike(expectedSheet) == true, "In \(colorScheme) mode")
        }

        await engine.shutdown()
    }

    /// What the sheet of `view` draws once it has stopped changing.
    private func drawingOfSheet(
        over view: some View,
        size: CGSize,
        colorScheme: ColorScheme,
        expected: Drawing? = nil
    ) async -> Drawing? {
        let window = HostedWindow(view, size: size, colorScheme: colorScheme)
        defer {
            window.window.attachedSheet.map(window.window.endSheet)
            window.close()
        }
        let drawing = await settledDrawing(expected: expected) {
            guard let content = window.window.attachedSheet?.contentView,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            return bitmap.cgImage.flatMap { Drawing($0, scale: window.window.backingScaleFactor) }
        }
        return drawing?.isBlank == false ? drawing : nil
    }
    #endif

    // MARK: - Weak Session Lifecycle, Coalesced Start, FIFO Pump, Dialog Queue & Covered Pages

    @Test("FyreEngine and FyreTabSession deallocate cleanly WITHOUT calling shutdown() or closeTab()")
    func engineAndSessionDeallocateWithoutShutdown() async throws {
        let host = ProgrammaticMockHost()

        let refs = try await runDropWithoutShutdownLifecycle(host: host)

        let released = await waitUntil {
            refs.engine == nil
                && refs.session == nil
                && refs.store == nil
                && refs.rootNode == nil
                && host.openTabs.isEmpty
        }
        #expect(released == true)
        #expect(refs.engine == nil)
        #expect(refs.session == nil)
        #expect(refs.store == nil)
        #expect(refs.rootNode == nil)
        #expect(host.delegate == nil)
        #expect(host.openTabs.isEmpty)
    }

    private func runDropWithoutShutdownLifecycle(host: ProgrammaticMockHost) async throws -> WeakLifecycleRefs {
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        let root = FyreSubtreeNode(id: 1, kind: .document, children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "Temp")])
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
        #expect(await waitUntil { session.store.root != nil } == true)

        return WeakLifecycleRefs(
            engine: engine,
            session: session,
            store: session.store,
            rootNode: session.store.root
        )
    }

    @Test("Concurrent FyreEngine.start() calls coalesce into a single host.start() invocation")
    func concurrentStartCallsCoalesce() async throws {
        let host = SlowAsyncMockHost()
        host.blockStart()
        let engine = FyreEngine(host: host, registry: .standard())

        let t1 = Task { try await engine.start() }
        await host.waitUntilStartEntered()
        let t2 = Task { try await engine.start() }
        let t3 = Task { try await engine.start() }

        await Task.yield()
        #expect(host.startCallCount == 1)

        host.releaseStart()
        try await t1.value
        try await t2.value
        try await t3.value

        #expect(host.startCallCount == 1)
        #expect(engine.isStarted == true)
        await engine.shutdown()
    }

    @Test("Cancelling openTab() mid-flight closes newly created host tab and throws CancellationError")
    func cancelledOpenTabClosesHostTabWithoutLeak() async throws {
        let host = SlowAsyncMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        try await engine.start()

        host.blockCreateTab()
        let openTask = Task { try await engine.openTab() }
        await host.waitUntilCreateTabEntered()

        openTask.cancel()
        host.releaseCreateTab()

        var caughtCancellation = false
        do {
            _ = try await openTask.value
        } catch is CancellationError {
            caughtCancellation = true
        }
        #expect(caughtCancellation == true)
        #expect(host.openTabs.isEmpty)
        #expect(host.closedTabIDs.count == 1)

        await engine.shutdown()
    }

    @Test("A tab gets the client profile that has changed while it opened")
    func profileChangesWhileATabOpens() async throws {
        let host = SlowAsyncMockHost()
        let engine = FyreEngine(host: host)
        engine.setClientProfile(FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .light))
        try await engine.start()

        host.blockCreateTab()
        let opening = Task { try await engine.openTab() }
        await host.waitUntilCreateTabEntered()
        let dark = FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .dark)
        engine.setClientProfile(dark)
        host.releaseCreateTab()

        let tabID = try await opening.value.id
        #expect(await waitUntil { host.clientProfileHistory.last { $0.tabID == tabID }?.profile == dark })
        await engine.shutdown()
    }

    @Test("Concurrent shutdown() during openTab() closes the tab and throws CancellationError")
    func shutdownDuringOpenTabClosesHostTabAndCancels() async throws {
        let host = SlowAsyncMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        try await engine.start()

        host.blockCreateTab()
        let openTask = Task { try await engine.openTab() }
        await host.waitUntilCreateTabEntered()

        let shutdownTask = Task { await engine.shutdown() }
        await Task.yield()
        host.releaseCreateTab()

        var caughtCancellation = false
        do {
            _ = try await openTask.value
        } catch is CancellationError {
            caughtCancellation = true
        }
        await shutdownTask.value

        #expect(caughtCancellation == true)
        #expect(host.openTabs.isEmpty)
        #expect(engine.isStarted == false)
    }

    @Test("Dialog requests queue strictly FIFO, promote on next turn, and dismiss on tab close")
    func dialogQueueFIFOAndDismissOnInvalidate() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let d1 = FyreDialogRequest(id: 101, tabID: session.id, kind: .alert(message: "First"))
        let d2 = FyreDialogRequest(id: 102, tabID: session.id, kind: .confirm(message: "Second"))
        let d3 = FyreDialogRequest(id: 103, tabID: session.id, kind: .prompt(message: "Third", defaultText: "abc"))

        host.emitDialog(d1)
        host.emitDialog(d2)
        host.emitDialog(d3)

        #expect(await waitUntil { session.activeDialog == d1 && session.pendingDialogCount == 2 } == true)

        // Responding to #1 clears activeDialog immediately and promotes #2 on the next MainActor turn.
        session.respondToDialog(.accepted(text: nil))
        #expect(session.activeDialog == nil)
        #expect(await waitUntil { session.activeDialog == d2 } == true)
        #expect(session.pendingDialogCount == 1)

        // Closing the tab while #2 is active and #3 is queued sends .dismissed for BOTH.
        await engine.closeTab(session)
        #expect(session.activeDialog == nil)
        #expect(session.pendingDialogCount == 0)

        let allResponded = await waitUntil { host.recordedDialogResponses.count == 3 }
        #expect(allResponded == true)
        // Each answer goes to the engine on its own, so they can arrive in any order.
        #expect(host.recordedDialogResponses.sorted { $0.requestID < $1.requestID } == [
            .init(requestID: 101, response: .accepted(text: nil)),
            .init(requestID: 102, response: .dismissed),
            .init(requestID: 103, response: .dismissed),
        ])

        await engine.shutdown()
    }

    @Test("Serialized per-tab outbound pump delivers bursts of inputs to host in strict FIFO order")
    func outboundPumpMaintainsStrictFIFOOrder() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        for index in 0..<25 {
            session.dispatchCustomEvent(1, name: "evt-\(index)")
        }

        #expect(await waitUntil { host.recordedInputs.count == 25 } == true)
        let names = host.recordedInputs.compactMap { recorded -> String? in
            if case .customEvent(_, let name, _, _) = recorded.event { return name }
            return nil
        }
        #expect(names == (0..<25).map { "evt-\($0)" })

        await engine.shutdown()
    }

    @Test("Intervening incremental commits before navigation event change only the new page and track lastFailedNavigationURL")
    func interveningIncrementalCommitChangesOnlyNewPageAndTracksFailedURL() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()

        let url1 = try #require(URL(string: "https://fyre.local/page1"))
        let url2 = try #require(URL(string: "https://fyre.local/page2"))
        let brokenURL = try #require(URL(string: "https://fyre.local/404"))

        // Initial page 1
        let root1 = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [FyreSubtreeNode(id: 2, kind: .text, textValue: "Page One DOM")]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root1)], sequence: 1)
        host.emitNavigation(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: url1, entryIndex: 0, entryKey: "p1")
        )
        #expect(await waitUntil { session.navigation.rootEntry?.id == "p1" } == true)

        // Page 2 reset commit arrives, followed by an incremental commit BEFORE page 2's navigation event!
        let root2 = FyreSubtreeNode(
            id: 10,
            kind: .document,
            children: [FyreSubtreeNode(id: 11, kind: .element, tagName: "VStack")]
        )
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root2)], sequence: 2)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: 11, name: "dataReady", value: "true")], sequence: 3)
        host.emitNavigation(
            FyreNavigationEvent(tabID: session.id, kind: .committed, url: url2, entryIndex: 1, entryKey: "p2")
        )

        #expect(await waitUntil { session.navigation.path.last?.id == "p2" } == true)
        #expect(session.navigation.coveredPage(for: "p1")?.root.textContent == "Page One DOM")

        // Navigation failure records lastFailedNavigationURL and clears on clearNavigationError().
        host.emitNavigationFailure(tabID: session.id, url: brokenURL, errorDescription: "404 Not Found")
        #expect(await waitUntil { session.lastFailedNavigationURL == brokenURL } == true)
        #expect(session.lastNavigationError == "404 Not Found")

        session.clearNavigationError()
        #expect(session.lastFailedNavigationURL == nil)
        #expect(session.lastNavigationError == nil)

        await engine.shutdown()
    }

    @Test("RefreshableModifier settles immediately on commit")
    func eventDrivenRefreshSettlement() async throws {
        let host = LocalVMLMockHost()
        let engine = FyreEngine(host: host, registry: .standard())
        let session = try await engine.openTab()
        _ = host.loadVML(#"<VStack id="root"><Text id="t1">Hello</Text></VStack>"#, into: session.id)
        #expect(await waitUntil { session.store.root != nil } == true)

        let rootNode = try #require(session.store.root?.children.first)

        // RefreshableModifier settles on the next commit, not when its timeout runs out.
        let seqBefore = session.store.lastSequence
        var hasSettled = false
        let refresh = Task {
            await RefreshableModifier.awaitRefreshSettlement(
                session: session,
                initialSequence: seqBefore,
                timeout: .seconds(3600)
            )
            hasSettled = true
        }
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: rootNode.id, name: "refreshed", value: "true")])
        #expect(await waitUntil { hasSettled } == true)
        #expect(session.store.lastSequence > seqBefore)
        refresh.cancel()

        await engine.shutdown()
    }
}
