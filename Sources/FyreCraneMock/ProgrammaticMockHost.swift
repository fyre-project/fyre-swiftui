import CCraneMock
import Foundation
import Synchronization
import FyreBridge

/// Errors raised by ``ProgrammaticMockHost`` lifecycle operations.
enum ProgrammaticMockHostError: Error, Sendable, Equatable, CustomStringConvertible {
    case hostShutDown

    var description: String {
        switch self {
        case .hostShutDown:
            return "ProgrammaticMockHost has been shut down; call start() before creating new tabs."
        }
    }
}

/// An engine for tests: it shows what the test sends, and remembers what the client has told it.
public final class ProgrammaticMockHost: FyreEngineHost, @unchecked Sendable {
    public struct RecordedInput: Sendable, Equatable {
        public let tabID: FyreTabID
        public let event: FyreInputEvent

        public init(tabID: FyreTabID, event: FyreInputEvent) {
            self.tabID = tabID
            self.event = event
        }
    }

    public enum NavigationAction: Sendable, Equatable {
        case navigate(url: URL, presentationHint: FyrePresentationHint? = nil)
        case reload
        case goHistory(delta: Int)
        case returnToEntry(key: String, url: URL, left: [String])
        case forgetEntry(key: String)
        case retry(isFromUser: Bool)
        case stop
        case close(promptUnload: Bool)
        case restoreTab(saved: Data, key: String)

        public static let goBack = goHistory(delta: -1)
        public static let goForward = goHistory(delta: 1)
    }

    public struct RecordedNavigation: Sendable, Equatable {
        public let tabID: FyreTabID
        public let action: NavigationAction

        public init(tabID: FyreTabID, action: NavigationAction) {
            self.tabID = tabID
            self.action = action
        }
    }

    public struct RecordedDialogResponse: Sendable, Equatable {
        public let requestID: UInt64
        public let response: FyreDialogResponse

        public init(requestID: UInt64, response: FyreDialogResponse) {
            self.requestID = requestID
            self.response = response
        }
    }

    public struct RecordedCallResponse: Sendable, Equatable {
        public let callID: UInt64
        public let response: FyreCallResponse

        public init(callID: UInt64, response: FyreCallResponse) {
            self.callID = callID
            self.response = response
        }
    }

    /// What the client has said about a file.
    public enum RecordedFileAnswer: Sendable, Equatable {
        case respond(id: UInt64, destination: URL?)
        case retry(id: UInt64)
    }

    /// What the client has said about the files that its pages show.
    public enum RecordedResource: Sendable, Equatable {
        case load(tabID: FyreTabID, request: FyreResourceRequest)
        case cancel(id: UInt64)
    }

    public struct RecordedClientProfile: Sendable, Equatable {
        /// `0` for the default profile.
        public let tabID: FyreTabID
        public let profile: FyreClientProfile

        public init(tabID: FyreTabID, profile: FyreClientProfile) {
            self.tabID = tabID
            self.profile = profile
        }
    }

    public enum LifecycleEvent: Sendable, Equatable {
        case hostStart
        case devToolsStart(FyreDevToolsOptions)
        case devToolsStop
        case hostShutdown
    }

    private struct SwiftState: Sendable {
        var stubDevToolsInfo: FyreDevToolsInfo?
        var stubDevToolsStartError: (any Error)?
        var isShutdown: Bool = false

        var openTabSet: Set<FyreTabID> = []
        var initialURLs: [FyreTabID: URL] = [:]
        var geometrySnapshots: [FyreTabID: GeometrySnapshot] = [:]
        var visibilityByTab: [FyreTabID: Bool] = [:]
        var viewportByTab: [FyreTabID: FyreViewportMetrics] = [:]
        var cssEnvByTab: [FyreTabID: FyreCSSEnv] = [:]

        var recordedDevToolsStarts: [FyreDevToolsOptions] = []
        var devToolsStopCount: Int = 0
        var lifecycleTrace: [LifecycleEvent] = []
        var dialectCapabilities: FyreDialectCapabilities?
        var dialectCapabilitiesUpdateCount: Int = 0
        var registeredCapabilities: [String: any FyreCapabilityProvider] = [:]

        // Baselines for resetRecordings() over Zig's append-only recording buffers.
        var inputsBaseline: Int = 0
        var navsBaseline: Int = 0
        var dialogsBaseline: Int = 0
        var profilesBaseline: Int = 0
        var reachabilityBaseline: Int = 0
        var memoryBaseline: Int = 0
        var resyncBaseline: UInt64 = 0
        var layoutBaseline: UInt64 = 0
        var flushBaseline: UInt64 = 0
        var clientProfileHistory: [RecordedClientProfile] = []
        var callResponses: [RecordedCallResponse] = []
        var fileAnswers: [RecordedFileAnswer] = []
        var resources: [RecordedResource] = []
        var resourceHandler: (@Sendable (FyreTabID, FyreResourceRequest) -> Void)?
        var sites: [String]?
    }

    private static let fallbackURL = URL(string: "about:blank")!

    private final class EventRelayBox: @unchecked Sendable {
        private struct WeakDelegate: @unchecked Sendable {
            weak var value: (any FyreHostDelegate)?
        }

        private let storage = Mutex<WeakDelegate>(WeakDelegate())

        var delegate: (any FyreHostDelegate)? {
            get { storage.withLock { $0.value } }
            set { storage.withLock { $0.value = newValue } }
        }

        func clear() {
            storage.withLock { $0.value = nil }
        }
    }

    private let handle: OpaquePointer
    private let lifecycleLock = Mutex<Void>(())
    private let eventRelay: EventRelayBox
    private let retainedEventRelay: Unmanaged<EventRelayBox>
    private let swiftState: Mutex<SwiftState>

    private static let cEventCallback: crane_mock_event_fn = { ctx, kind, tabID, payload in
        guard let ctx else { return }
        let relay = Unmanaged<EventRelayBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let delegate = relay.delegate else { return }
        var decoder = CraneWireDecoder(bytes: payload)

        switch kind {
        case UInt32(CRANE_EVENT_RENDER_COMMIT.rawValue):
            delegate.receiveCommit(from: &decoder, tabID: tabID)
        case UInt32(CRANE_EVENT_NAVIGATION.rawValue):
            if let nav = try? decoder.readNavigationEvent() {
                delegate.hostDidEmitNavigation(nav)
            }
        case UInt32(CRANE_EVENT_NAVIGATION_STARTED.rawValue):
            if let start = try? decoder.readNavigationStart() {
                delegate.hostDidStartNavigation(start)
            }
        case UInt32(CRANE_EVENT_NAVIGATION_ABORTED.rawValue):
            if let end = try? decoder.readNavigationAbort() {
                delegate.hostDidAbortNavigation(tabID: end.tabID, reason: end.reason)
            }
        case UInt32(CRANE_EVENT_DIALOG_REQUEST.rawValue):
            if let req = try? decoder.readDialogRequest() {
                delegate.hostDidRequestDialog(req)
            }
        case UInt32(CRANE_EVENT_CONSOLE.rawValue):
            if let (tabID, level, message) = try? decoder.readConsolePayload() {
                delegate.hostDidEmitConsole(tabID: tabID, level: level, message: message)
            }
        case UInt32(CRANE_EVENT_NAVIGATION_FAILURE.rawValue):
            if let (failTabID, failure) = try? decoder.readNavigationFailure() {
                delegate.hostDidFailNavigation(tabID: failTabID, failure: failure)
            }
        case UInt32(CRANE_EVENT_CONNECTION_STATE.rawValue):
            if let connState = try? decoder.readConnectionState() {
                delegate.hostDidChangeConnectionState(tabID: tabID, state: connState)
            }
        case UInt32(CRANE_EVENT_FONT_FACE.rawValue):
            if let ff = try? decoder.readFontFacePayload() {
                delegate.hostDidDeclareFontFace(ff)
            }
        case UInt32(CRANE_EVENT_OPEN_URL.rawValue):
            if let request = try? decoder.readOpenURLRequest() {
                delegate.hostDidRequestOpenURL(request)
            }
        case UInt32(CRANE_EVENT_CALL.rawValue):
            if let call = try? decoder.readCall() {
                delegate.hostDidRequestCall(call)
            }
        case UInt32(CRANE_EVENT_MEASURE.rawValue):
            if let request = try? decoder.readMeasurementRequest() {
                delegate.hostDidRequestMeasurement(tabID: request.tabID, mode: request.mode)
            }
        case UInt32(CRANE_EVENT_REQUEST_CANCELLED.rawValue):
            if let request = try? decoder.readCancelledRequest() {
                delegate.hostDidCancelRequest(request)
            }
        case UInt32(CRANE_EVENT_HOVER.rawValue):
            if let request = try? decoder.readHoverRequest() {
                delegate.hostDidRequestHover(tabID: request.tabID, isWanted: request.isWanted)
            }
        case UInt32(CRANE_EVENT_INVALID_CONTROLS.rawValue):
            if let invalid = try? decoder.readInvalidControls() {
                delegate.hostDidFindInvalidControls(invalid)
            }
        case UInt32(CRANE_EVENT_DISMISS.rawValue):
            if let dismissal = try? decoder.readDismissal() {
                delegate.hostDidRequestDismissal(dismissal)
            }
        case UInt32(CRANE_EVENT_BEFOREUNLOAD.rawValue):
            if let page = try? decoder.readBeforeUnload() {
                delegate.hostDidChangeBeforeUnload(tabID: page.tabID, entryIndex: page.entryIndex)
            }
        case UInt32(CRANE_EVENT_ACTIVATED.rawValue):
            if let end = try? decoder.readClickEnd() {
                delegate.hostDidFinishClick(tabID: end.tabID, nodeID: end.nodeID)
            }
        case UInt32(CRANE_EVENT_REFRESHED.rawValue):
            if let end = try? decoder.readRefreshEnd() {
                delegate.hostDidFinishRefresh(tabID: end.tabID, nodeID: end.nodeID, hasWaited: end.hasWaited)
            }
        case UInt32(CRANE_EVENT_TAB_DESTROYED.rawValue):
            if let tabID = try? decoder.readU64() {
                delegate.hostDidDestroyTab(tabID)
            }
        case UInt32(CRANE_EVENT_FILE.rawValue):
            if let offer = try? decoder.readFileOffer() {
                delegate.hostDidOfferFile(offer)
            }
        case UInt32(CRANE_EVENT_FILE_PROGRESS.rawValue):
            if let progress = try? decoder.readFileProgress() {
                delegate.hostDidReportFile(progress)
            }
        case UInt32(CRANE_EVENT_RESOURCE.rawValue):
            if let event = try? decoder.readResourceEvent() {
                delegate.hostDidReceiveResource(event)
            }
        default:
            break
        }
    }

    public init() {
        self.swiftState = Mutex(SwiftState())

        let created: OpaquePointer? = withCraneBytes("swiftui") { dialectBytes in
            var opts = crane_mock_host_options_t(
                struct_size: UInt32(MemoryLayout<crane_mock_host_options_t>.size),
                mode: UInt32(CRANE_HOST_MODE_PROGRAMMATIC.rawValue),
                dialect: dialectBytes,
                on_event: nil,
                event_ctx: nil
            )
            return crane_mock_host_create(&opts)
        }
        guard let ptr = created else {
            fatalError("crane_mock_host_create failed to allocate ProgrammaticMockHost")
        }
        self.handle = ptr
        let relay = EventRelayBox()
        self.eventRelay = relay
        self.retainedEventRelay = Unmanaged.passRetained(relay)
        crane_mock_host_set_delegate(handle, Self.cEventCallback, retainedEventRelay.toOpaque())
    }

    deinit {
        eventRelay.clear()
        lifecycleLock.withLock { _ in
            crane_mock_host_set_delegate(handle, nil, nil)
            crane_mock_host_shutdown(handle)
            crane_mock_host_destroy(handle)
        }
        retainedEventRelay.release()
    }

    // MARK: - FyreEngineHost

    public static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? {
        FyreAddress(crane: address, relativeTo: page)
    }

    public func parse(_ vml: String, manifest: FyreDialectManifest) throws -> FyreSubtreeNode {
        var firstID: FyreNodeID = 1
        return try LocalVMLParser.parse(vml, manifest: manifest, startingNodeID: &firstID)
    }

    public var delegate: (any FyreHostDelegate)? {
        get { eventRelay.delegate }
        set { eventRelay.delegate = newValue }
    }

    public func setStubDevToolsInfo(_ info: FyreDevToolsInfo?) {
        swiftState.withLock { $0.stubDevToolsInfo = info }
    }

    public func setStubDevToolsStartError(_ error: (any Error)?) {
        swiftState.withLock { $0.stubDevToolsStartError = error }
    }

    public func start() async throws {
        swiftState.withLock { state in
            state.isShutdown = false
            state.lifecycleTrace.append(.hostStart)
        }
        lifecycleLock.withLock { _ in
            _ = crane_mock_host_start(handle)
            crane_mock_host_set_delegate(handle, Self.cEventCallback, retainedEventRelay.toOpaque())
        }
    }

    public func startDevTools(_ options: FyreDevToolsOptions) async throws -> FyreDevToolsInfo? {
        let (stubError, stubInfo): ((any Error)?, FyreDevToolsInfo?) = try swiftState.withLock { state in
            guard !state.isShutdown else {
                throw ProgrammaticMockHostError.hostShutDown
            }
            state.recordedDevToolsStarts.append(options)
            state.lifecycleTrace.append(.devToolsStart(options))
            return (state.stubDevToolsStartError, state.stubDevToolsInfo)
        }
        if let stubError {
            throw stubError
        }
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDevToolsOptions(options)
        var outInfoWire = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { optBytes in
            crane_mock_host_start_devtools(handle, optBytes, &outInfoWire)
        }
        defer { crane_bytes_free(outInfoWire) }
        if status == CRANE_MOCK_ERR_SHUTDOWN {
            throw ProgrammaticMockHostError.hostShutDown
        }
        guard status == CRANE_MOCK_OK else {
            throw mapCraneStatusError(status, context: "startDevTools")
        }
        if let stubInfo {
            return stubInfo
        }
        var decoder = CraneWireDecoder(owned: outInfoWire)
        guard let decoded = try? decoder.readDevToolsInfo(), decoded.active else {
            return nil
        }
        return decoded.info
    }

    public func stopDevTools() async {
        swiftState.withLock { state in
            state.devToolsStopCount += 1
            state.lifecycleTrace.append(.devToolsStop)
        }
        crane_mock_host_stop_devtools(handle)
    }

    public func shutdown() async {
        let evicted: ([FyreTabID: GeometrySnapshot], [String: any FyreCapabilityProvider]) = swiftState.withLock { state in
            state.isShutdown = true
            state.lifecycleTrace.append(.hostShutdown)
            state.openTabSet.removeAll()
            state.initialURLs.removeAll()
            let oldGeoms = state.geometrySnapshots
            state.geometrySnapshots = [:]
            state.visibilityByTab.removeAll()
            state.viewportByTab.removeAll()
            state.cssEnvByTab.removeAll()
            let oldCaps = state.registeredCapabilities
            state.registeredCapabilities = [:]
            return (oldGeoms, oldCaps)
        }
        lifecycleLock.withLock { _ in
            crane_mock_host_set_delegate(handle, nil, nil)
            crane_mock_host_shutdown(handle)
        }
        withExtendedLifetime(evicted) {}
    }

    public func setSites(_ sites: [String]) async {
        swiftState.withLock { $0.sites = sites }
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeStringList(sites)
        withCraneBytes(encoder.bytes) { crane_mock_host_set_sites(handle, $0) }
    }

    public func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        var encoder = CraneWireEncoder(capacity: 256)
        if let profile { encoder.writeClientProfile(profile) }
        var tabID: crane_tab_id = 0
        let status = withCraneBytes(initialURL?.absoluteString ?? "") { urlBytes in
            withCraneBytes(encoder.bytes) { profileBytes in
                crane_mock_host_create_tab(handle, urlBytes, profileBytes, isScriptClosable, &tabID)
            }
        }
        if status == CRANE_MOCK_ERR_SHUTDOWN {
            throw ProgrammaticMockHostError.hostShutDown
        }
        guard status == CRANE_MOCK_OK else {
            throw ProgrammaticMockHostError.hostShutDown
        }

        let replacedGeometry: GeometrySnapshot? = swiftState.withLock { state in
            state.openTabSet.insert(tabID)
            if let initialURL {
                state.initialURLs[tabID] = initialURL
            }
            if let profile {
                state.clientProfileHistory.append(RecordedClientProfile(tabID: tabID, profile: profile))
            }
            return state.geometrySnapshots.updateValue(geometry, forKey: tabID)
        }
        withExtendedLifetime(replacedGeometry) {}
        CraneGeometry.follow(geometry, of: tabID, in: handle)
        return tabID
    }

    public func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        let evictedGeometry: GeometrySnapshot? = swiftState.withLock { state in
            state.openTabSet.remove(tabID)
            state.initialURLs.removeValue(forKey: tabID)
            state.visibilityByTab.removeValue(forKey: tabID)
            state.viewportByTab.removeValue(forKey: tabID)
            state.cssEnvByTab.removeValue(forKey: tabID)
            return state.geometrySnapshots.removeValue(forKey: tabID)
        }
        crane_mock_host_close_tab(handle, tabID, promptUnload)
        withExtendedLifetime(evictedGeometry) {}
    }

    public func navigate(tabID: FyreTabID, url: URL, presentationHint: FyrePresentationHint?) async {
        withCraneBytes(url.absoluteString) { urlBytes in
            crane_mock_host_navigate(handle, tabID, urlBytes, presentationHint.number)
        }
    }

    public func reload(tabID: FyreTabID) async {
        crane_mock_host_reload(handle, tabID)
    }

    public func retry(tabID: FyreTabID, isFromUser: Bool) async {
        crane_mock_host_retry(handle, tabID, isFromUser)
    }

    public func stop(tabID: FyreTabID) async {
        crane_mock_host_stop(handle, tabID)
    }

    public func goHistory(tabID: FyreTabID, delta: Int) async {
        crane_mock_host_go_history(handle, tabID, Int64(delta))
    }

    public func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeStringList(left)
        withCraneBytes(entryKey) { key in
            withCraneBytes(url.absoluteString) { url in
                withCraneBytes(encoder.bytes) { crane_mock_host_return_to_entry(handle, tabID, key, url, $0) }
            }
        }
    }

    public func saveTab(tabID: FyreTabID, maxBytes: Int) -> Data {
        var saved = crane_owned_bytes_t()
        defer { crane_bytes_free(saved) }
        _ = crane_mock_host_save_tab(handle, tabID, max(0, maxBytes), &saved)
        return saved.ptr.map { Data(bytes: $0, count: saved.len) } ?? Data()
    }

    public func restoreTab(tabID: FyreTabID, saved: Data, entryKey: String) async -> Bool {
        withCraneBytes(saved) { bytes in
            withCraneBytes(entryKey) { crane_mock_host_restore_tab(handle, tabID, bytes, $0) == CRANE_MOCK_OK }
        }
    }

    public func forgetEntry(tabID: FyreTabID, entryKey: String) async {
        withCraneBytes(entryKey) { crane_mock_host_forget_entry(handle, tabID, $0) }
    }

    public func requestResync(tabID: FyreTabID) async {
        crane_mock_host_request_resync(handle, tabID)
    }

    public func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeInputEvent(event)
        withCraneBytes(encoder.bytes) { inputBytes in
            crane_mock_host_dispatch_input(handle, tabID, inputBytes)
        }
    }

    public func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDialogResponse(response)
        withCraneBytes(encoder.bytes) { respBytes in
            crane_mock_host_respond_dialog(handle, requestID, respBytes)
        }
    }

    public func respondToCall(id: UInt64, response: FyreCallResponse) async {
        swiftState.withLock { $0.callResponses.append(RecordedCallResponse(callID: id, response: response)) }
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeCallResponse(response)
        withCraneBytes(encoder.bytes) { crane_mock_host_respond_call(handle, id, $0) }
    }

    public func respondToFile(id: UInt64, destination: URL?) async {
        swiftState.withLock { $0.fileAnswers.append(.respond(id: id, destination: destination)) }
    }

    public func retryFile(id: UInt64) async {
        swiftState.withLock { $0.fileAnswers.append(.retry(id: id)) }
    }

    public func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {
        let handler = swiftState.withLock { state in
            state.resources.append(.load(tabID: tabID, request: request))
            return state.resourceHandler
        }
        handler?(tabID, request)
    }

    public func cancelResource(id: UInt64) {
        swiftState.withLock { $0.resources.append(.cancel(id: id)) }
    }

    /// Allows everything.
    public func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] { urls.map { _ in true } }

    /// Allows every website.
    public func webFrame(tabID: FyreTabID, nodeID: FyreNodeID, url: String) async -> FyreWebFrame? {
        URL(string: url).map { FyreWebFrame(url: $0) }
    }

    public func notifyLayoutUpdated(tabID: FyreTabID) async {
        crane_mock_host_notify_layout_updated(handle, tabID)
    }

    public func setVisibility(tabID: FyreTabID, visible: Bool) async {
        swiftState.withLock { state in
            guard !state.isShutdown, state.openTabSet.contains(tabID) else { return }
            state.visibilityByTab[tabID] = visible
        }
        crane_mock_host_set_visibility(handle, tabID, visible)
    }

    public func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async {
        swiftState.withLock { state in
            guard !state.isShutdown, state.openTabSet.contains(tabID) else { return }
            state.viewportByTab[tabID] = metrics
        }
        let cVP = crane_viewport_metrics_t(
            width: metrics.width,
            height: metrics.height,
            scale_factor: metrics.scaleFactor,
            refresh_rate_hz: metrics.refreshRateHz
        )
        crane_mock_host_set_viewport(handle, tabID, cVP)
    }

    public func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async {
        swiftState.withLock { state in
            guard !state.isShutdown, state.openTabSet.contains(tabID) else { return }
            state.cssEnvByTab[tabID] = env
        }
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeCSSEnv(env)
        withCraneBytes(encoder.bytes) { envBytes in
            crane_mock_host_set_css_env(handle, tabID, envBytes)
        }
    }

    public func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {
        let shouldRecord = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            state.clientProfileHistory.append(RecordedClientProfile(tabID: tabID, profile: profile))
            return true
        }
        guard shouldRecord else { return }
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(profile)
        withCraneBytes(encoder.bytes) { profBytes in
            crane_mock_host_set_client_profile(handle, tabID, profBytes)
        }
    }

    public func setNetworkReachability(_ reachability: FyreReachabilityState) async {
        var encoder = CraneWireEncoder(capacity: 32)
        encoder.writeReachability(reachability)
        withCraneBytes(encoder.bytes) { reachBytes in
            crane_mock_host_set_network_reachability(handle, reachBytes)
        }
    }

    public func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async {
        let raw: UInt8 = (level == .critical) ? 1 : 0
        crane_mock_host_notify_memory_pressure(handle, raw)
    }

    public func flushStorage() async {
        crane_mock_host_flush_storage(handle)
    }

    public func registerCapability(_ provider: any FyreCapabilityProvider) async {
        let capabilityID = provider.capabilityID
        let (stored, evicted): (Bool, (any FyreCapabilityProvider)?) = swiftState.withLock { state in
            guard !state.isShutdown else { return (false, nil) }
            return (true, state.registeredCapabilities.updateValue(provider, forKey: capabilityID))
        }
        if stored {
            withCraneBytes(capabilityID) { idBytes in
                crane_mock_host_register_capability_id(handle, idBytes)
            }
        }
        withExtendedLifetime(evicted) {}
    }

    public func unregisterCapability(id: String) async {
        let (shouldUnregister, evicted): (Bool, (any FyreCapabilityProvider)?) = swiftState.withLock { state in
            guard !state.isShutdown else { return (false, nil) }
            return (true, state.registeredCapabilities.removeValue(forKey: id))
        }
        if shouldUnregister {
            withCraneBytes(id) { idBytes in
                crane_mock_host_unregister_capability_id(handle, idBytes)
            }
        }
        withExtendedLifetime(evicted) {}
    }

    public func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async {
        let evicted: FyreDialectCapabilities? = swiftState.withLock { state in
            guard !state.isShutdown else { return nil }
            let previous = state.dialectCapabilities
            state.dialectCapabilities = capabilities
            state.dialectCapabilitiesUpdateCount += 1
            return previous
        }
        var encoder = CraneWireEncoder(capacity: 512)
        encoder.writeDialectCapabilities(capabilities)
        withCraneBytes(encoder.bytes) { capsBytes in
            crane_mock_host_set_dialect_capabilities(handle, capsBytes, nil, nil, nil)
        }
        withExtendedLifetime(evicted) {}
    }

    public func registerDialectManifest(_ manifest: FyreDialectManifest) async throws {
        var encoder = CraneWireEncoder(capacity: 1024)
        encoder.writeDialectManifest(manifest)
        var why = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { manifestBytes in
            crane_mock_host_register_dialect_manifest(handle, manifestBytes, &why)
        }
        defer { crane_bytes_free(why) }
        guard status == CRANE_MOCK_OK else {
            throw mapCraneStatusError(status, why: why, context: "registerDialectManifest(\(manifest.dialect))")
        }
    }

    public func queryDialectManifest() async -> FyreDialectManifest? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_DIALECT_MANIFEST.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK, outWire.len > 0 else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readDialectManifest()
    }

    // MARK: - Recorded State Inspection

    public var isStarted: Bool {
        querySummary()?.isStarted ?? false
    }

    public var isShutdown: Bool {
        querySummary()?.isShutdown ?? false
    }

    public var recordedInputs: [RecordedInput] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_INPUTS.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedInputs() else { return [] }
        let baseline = swiftState.withLock { $0.inputsBaseline }
        guard baseline < all.count else { return [] }
        return all[baseline...].map { RecordedInput(tabID: $0.tabID, event: $0.event) }
    }

    public var recordedNavigations: [RecordedNavigation] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_NAVS.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedNavs() else { return [] }
        let baseline = swiftState.withLock { $0.navsBaseline }
        guard baseline < all.count else { return [] }
        return all[baseline...].map { item in
            switch item.action {
            case let .navigate(urlStr, hint):
                let url = URL(string: urlStr) ?? Self.fallbackURL
                return RecordedNavigation(tabID: item.tabID, action: .navigate(url: url, presentationHint: hint))
            case .reload:
                return RecordedNavigation(tabID: item.tabID, action: .reload)
            case let .goHistory(delta):
                return RecordedNavigation(tabID: item.tabID, action: .goHistory(delta: Int(clamping: delta)))
            case let .returnToEntry(key, urlStr, left):
                let url = URL(string: urlStr) ?? Self.fallbackURL
                return RecordedNavigation(tabID: item.tabID, action: .returnToEntry(key: key, url: url, left: left))
            case let .forgetEntry(key):
                return RecordedNavigation(tabID: item.tabID, action: .forgetEntry(key: key))
            case let .retry(isFromUser):
                return RecordedNavigation(tabID: item.tabID, action: .retry(isFromUser: isFromUser))
            case .stop:
                return RecordedNavigation(tabID: item.tabID, action: .stop)
            case let .close(promptUnload):
                return RecordedNavigation(tabID: item.tabID, action: .close(promptUnload: promptUnload))
            case let .restoreTab(saved, key):
                return RecordedNavigation(tabID: item.tabID, action: .restoreTab(saved: saved, key: key))
            }
        }
    }

    public var recordedDialogResponses: [RecordedDialogResponse] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_DIALOGS.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedDialogs() else { return [] }
        let baseline = swiftState.withLock { $0.dialogsBaseline }
        guard baseline < all.count else { return [] }
        return all[baseline...].map { RecordedDialogResponse(requestID: $0.requestID, response: $0.response) }
    }

    /// Every answer that the client has given, also a second one to the same call.
    public var recordedCallResponses: [RecordedCallResponse] {
        swiftState.withLock { $0.callResponses }
    }

    /// What the client has said about the files that the test has offered with ``emitFileOffer(_:)``.
    public var recordedFileAnswers: [RecordedFileAnswer] {
        swiftState.withLock { $0.fileAnswers }
    }

    /// The files that the client has asked for, and those that it needs no longer.
    public var recordedResources: [RecordedResource] {
        swiftState.withLock { $0.resources }
    }

    /// Lets the test play the engine: `handler` gets each file that the client asks for, and ``emitResource(_:)`` sends what comes.
    public func onLoadResource(_ handler: @escaping @Sendable (FyreTabID, FyreResourceRequest) -> Void) {
        let old = swiftState.withLock { state in
            defer { state.resourceHandler = handler }
            return state.resourceHandler
        }
        withExtendedLifetime(old) {}
    }

    /// The app's own sites, or `nil` if the client has not named any.
    public var sites: [String]? {
        swiftState.withLock { $0.sites }
    }

    public var recordedDevToolsStarts: [FyreDevToolsOptions] {
        swiftState.withLock { $0.recordedDevToolsStarts }
    }

    public var devToolsStopCount: Int {
        swiftState.withLock { $0.devToolsStopCount }
    }

    public var lifecycleTrace: [LifecycleEvent] {
        swiftState.withLock { $0.lifecycleTrace }
    }

    public var resyncRequestCount: Int {
        let total = querySummary()?.resyncRequestCount ?? 0
        let baseline = swiftState.withLock { $0.resyncBaseline }
        return total >= baseline ? Int(total - baseline) : 0
    }

    public var layoutUpdateCount: Int {
        let total = querySummary()?.layoutUpdateCount ?? 0
        let baseline = swiftState.withLock { $0.layoutBaseline }
        return total >= baseline ? Int(total - baseline) : 0
    }

    public var clientProfileHistory: [RecordedClientProfile] {
        swiftState.withLock { $0.clientProfileHistory }
    }

    public var recordedReachabilityStates: [FyreReachabilityState] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_REACHABILITY.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedReachability() else { return [] }
        let baseline = swiftState.withLock { $0.reachabilityBaseline }
        guard baseline < all.count else { return [] }
        return Array(all[baseline...])
    }

    public var dialectCapabilities: FyreDialectCapabilities? {
        swiftState.withLock { $0.dialectCapabilities }
    }

    public var dialectCapabilitiesUpdateCount: Int {
        swiftState.withLock { $0.dialectCapabilitiesUpdateCount }
    }

    public var memoryPressureEvents: [FyreMemoryPressureLevel] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_MEMORY.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedMemory() else { return [] }
        let baseline = swiftState.withLock { $0.memoryBaseline }
        guard baseline < all.count else { return [] }
        return Array(all[baseline...])
    }

    public var flushStorageCount: Int {
        let total = querySummary()?.flushStorageCount ?? 0
        let baseline = swiftState.withLock { $0.flushBaseline }
        return total >= baseline ? Int(total - baseline) : 0
    }

    public var registeredCapabilities: [String: any FyreCapabilityProvider] {
        swiftState.withLock { $0.registeredCapabilities }
    }

    public var openTabs: [FyreTabID] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_OPEN_TABS.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        return (try? decoder.readOpenTabs()) ?? []
    }

    public func initialURL(for tabID: FyreTabID) -> URL? {
        swiftState.withLock { $0.initialURLs[tabID] }
    }

    public func visibility(for tabID: FyreTabID) -> Bool? {
        swiftState.withLock { $0.visibilityByTab[tabID] }
    }

    public func viewport(for tabID: FyreTabID) -> FyreViewportMetrics? {
        swiftState.withLock { $0.viewportByTab[tabID] }
    }

    public func cssEnv(for tabID: FyreTabID) -> FyreCSSEnv? {
        swiftState.withLock { $0.cssEnvByTab[tabID] }
    }

    /// Queries the active DevTools / MCP connection endpoints from `crane-mock` (`CRANE_QUERY_DEVTOOLS_INFO`).
    public func queryDevToolsInfo() -> FyreDevToolsInfo? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_DEVTOOLS_INFO.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK, outWire.len > 0 else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let decoded = try? decoder.readDevToolsInfo(), decoded.active else { return nil }
        return decoded.info
    }

    // MARK: - Test Driving Helpers

    public func emitCommit(_ commit: RenderCommit) {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeRenderCommit(commit)
        withCraneBytes(encoder.bytes) { wireBytes in
            crane_mock_host_emit_commit(handle, wireBytes)
        }
    }

    @discardableResult
    public func emitOps(
        tabID: FyreTabID,
        ops: [RenderOp],
        animation: String? = nil,
        sequence: UInt64? = nil
    ) -> RenderCommit {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeRenderOps(ops)
        var outCommitWire = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { opsBytes in
            withCraneBytes(animation ?? "") { animationBytes in
                crane_mock_host_emit_ops(
                    handle,
                    tabID,
                    opsBytes,
                    animationBytes,
                    sequence != nil,
                    sequence ?? 0,
                    &outCommitWire
                )
            }
        }
        defer { crane_bytes_free(outCommitWire) }
        guard status == CRANE_MOCK_OK else {
            return RenderCommit(tabID: tabID, sequence: 0, ops: [])
        }
        var decoder = CraneWireDecoder(owned: outCommitWire)
        return (try? decoder.readRenderCommit()) ?? RenderCommit(tabID: tabID, sequence: 0, ops: [])
    }

    public func emitNavigation(_ event: FyreNavigationEvent) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeNavigationEvent(event)
        withCraneBytes(encoder.bytes) { navBytes in
            crane_mock_host_emit_navigation(handle, navBytes)
        }
    }

    public func emitDialog(_ request: FyreDialogRequest) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeDialogRequest(request)
        withCraneBytes(encoder.bytes) { dialogBytes in
            crane_mock_host_emit_dialog(handle, dialogBytes)
        }
    }

    /// Lets a page make a call. ``recordedCallResponses`` has the answers.
    public func emitCall(_ call: FyreCall) {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeCall(call)
        withCraneBytes(encoder.bytes) { crane_mock_host_emit_call(handle, $0) }
    }

    /// Asks the client to open an address outside of the tab.
    public func emitOpenURL(_ request: FyreOpenURLRequest) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeOpenURLRequest(request)
        withCraneBytes(encoder.bytes) { crane_mock_host_emit_open_url(handle, $0) }
    }

    /// Sends an event with these bytes, also if they are broken. `kind` is a `crane_mock_event_kind`, such as 1 for a
    /// commit.
    public func emitEvent(kind: UInt32, tabID: FyreTabID, payload: Data) {
        withCraneBytes(payload) { crane_mock_host_emit_event(handle, kind, tabID, $0) }
    }

    /// Asks the client where the elements of `tabID` are.
    public func emitMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode) {
        crane_mock_host_emit_measure(handle, tabID, mode.rawValue)
    }

    /// Says whether the page of `tabID` needs to know where the pointer is, as if a script had started or stopped to listen.
    public func emitHover(tabID: FyreTabID, isWanted: Bool) {
        crane_mock_host_emit_hover(handle, tabID, isWanted)
    }

    /// Says that a tab begins to load a page.
    public func emitNavigationStart(_ start: FyreNavigationStart) {
        var encoder = CraneWireEncoder()
        encoder.writeNavigationStart(start)
        emitEvent(kind: UInt32(CRANE_EVENT_NAVIGATION_STARTED.rawValue), tabID: start.tabID, payload: Data(encoder.bytes))
    }

    /// Says that the page does not come that a tab loads.
    public func emitNavigationAbort(tabID: FyreTabID, reason: FyreNavigationAbortReason) {
        var encoder = CraneWireEncoder()
        encoder.writeNavigationAbort(tabID: tabID, reason: reason)
        emitEvent(kind: UInt32(CRANE_EVENT_NAVIGATION_ABORTED.rawValue), tabID: tabID, payload: Data(encoder.bytes))
    }

    /// Says that the click on an element is over. This engine does not say it by itself.
    public func emitClickEnd(tabID: FyreTabID, nodeID: FyreNodeID) {
        var encoder = CraneWireEncoder()
        encoder.writeClickEnd(tabID: tabID, nodeID: nodeID)
        emitEvent(kind: UInt32(CRANE_EVENT_ACTIVATED.rawValue), tabID: tabID, payload: Data(encoder.bytes))
    }

    /// Says that the page is done with the `refresh` of an element. This engine does not say it by itself.
    public func emitRefreshEnd(tabID: FyreTabID, nodeID: FyreNodeID, hasWaited: Bool) {
        var encoder = CraneWireEncoder()
        encoder.writeRefreshEnd(tabID: tabID, nodeID: nodeID, hasWaited: hasWaited)
        emitEvent(kind: UInt32(CRANE_EVENT_REFRESHED.rawValue), tabID: tabID, payload: Data(encoder.bytes))
    }

    /// Says which controls of a form have a wrong value.
    public func emitInvalidControls(_ invalid: FyreInvalidControls) {
        var encoder = CraneWireEncoder()
        encoder.writeInvalidControls(invalid)
        emitEvent(kind: UInt32(CRANE_EVENT_INVALID_CONTROLS.rawValue), tabID: invalid.tabID, payload: Data(encoder.bytes))
    }

    /// Asks the client to close what is around a form.
    public func emitDismissal(_ dismissal: FyreDismissal) {
        var encoder = CraneWireEncoder()
        encoder.writeDismissal(dismissal)
        emitEvent(kind: UInt32(CRANE_EVENT_DISMISS.rawValue), tabID: dismissal.tabID, payload: Data(encoder.bytes))
    }

    /// Offers a file. The test plays the engine, and writes to the place that the client has named in ``recordedFileAnswers``.
    public func emitFileOffer(_ offer: FyreFileOffer) {
        var encoder = CraneWireEncoder()
        encoder.writeFileOffer(offer)
        emitEvent(kind: UInt32(CRANE_EVENT_FILE.rawValue), tabID: offer.tabID, payload: Data(encoder.bytes))
    }

    /// Says how much of a file is there.
    public func emitFileProgress(_ progress: FyreFileProgress) {
        var encoder = CraneWireEncoder()
        encoder.writeFileProgress(progress)
        emitEvent(kind: UInt32(CRANE_EVENT_FILE_PROGRESS.rawValue), tabID: progress.tabID, payload: Data(encoder.bytes))
    }

    /// Sends the next part of a file that the client has asked for.
    public func emitResource(_ event: FyreResourceEvent) {
        var encoder = CraneWireEncoder()
        encoder.writeResourceEvent(event)
        emitEvent(kind: UInt32(CRANE_EVENT_RESOURCE.rawValue), tabID: event.tabID, payload: Data(encoder.bytes))
    }

    /// Says which page can ask before the user leaves it.
    public func emitBeforeUnload(tabID: FyreTabID, entryIndex: Int?) {
        var encoder = CraneWireEncoder()
        encoder.writeBeforeUnload(tabID: tabID, entryIndex: entryIndex)
        emitEvent(kind: UInt32(CRANE_EVENT_BEFOREUNLOAD.rawValue), tabID: tabID, payload: Data(encoder.bytes))
    }

    public func emitConsole(tabID: FyreTabID = 0, level: FyreConsoleLevel, message: String) {
        let lvl: UInt8
        switch level {
        case .debug: lvl = 0
        case .log: lvl = 1
        case .info: lvl = 2
        case .warning: lvl = 3
        case .error: lvl = 4
        }
        withCraneBytes(message) { msgBytes in
            crane_mock_host_emit_console(handle, tabID, lvl, msgBytes)
        }
    }

    public func emitNavigationFailure(tabID: FyreTabID, url: URL, errorDescription: String) {
        emitNavigationFailure(
            tabID: tabID,
            failure: FyreNavigationFailure(
                url: url,
                message: errorDescription,
                statusCode: nil,
                isOffline: false
            )
        )
    }

    public func emitNavigationFailure(tabID: FyreTabID, failure: FyreNavigationFailure) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeNavigationFailure(tabID: tabID, failure: failure)
        withCraneBytes(encoder.bytes) { failBytes in
            crane_mock_host_emit_navigation_failure(handle, tabID, failBytes)
        }
    }

    public func emitConnectionState(tabID: FyreTabID, state connectionState: FyreConnectionState) {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeConnectionState(tabID: tabID, state: connectionState)
        withCraneBytes(encoder.bytes) { stateBytes in
            crane_mock_host_simulate_connection_state(handle, tabID, stateBytes)
        }
    }

    public func emitFontFace(_ payload: FyreFontFacePayload) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeFontFacePayload(payload)
        withCraneBytes(encoder.bytes) { ffBytes in
            crane_mock_host_emit_font_face(handle, ffBytes)
        }
    }

    public func geometrySnapshot(for tabID: FyreTabID) -> GeometrySnapshot? {
        swiftState.withLock { $0.geometrySnapshots[tabID] }
    }

    public func resetRecordings() {
        let summary = querySummary()
        swiftState.withLock { state in
            if let summary {
                state.inputsBaseline = Int(summary.recordedInputsCount)
                state.navsBaseline = Int(summary.recordedNavsCount)
                state.dialogsBaseline = Int(summary.recordedDialogsCount)
                state.profilesBaseline = Int(summary.recordedProfilesCount)
                state.reachabilityBaseline = Int(summary.recordedReachabilityCount)
                state.memoryBaseline = Int(summary.recordedMemoryCount)
                state.resyncBaseline = summary.resyncRequestCount
                state.layoutBaseline = summary.layoutUpdateCount
                state.flushBaseline = summary.flushStorageCount
            }
            state.recordedDevToolsStarts.removeAll()
            state.devToolsStopCount = 0
            state.lifecycleTrace.removeAll()
            state.clientProfileHistory.removeAll()
            state.callResponses.removeAll()
            state.fileAnswers.removeAll()
            state.resources.removeAll()
            state.dialectCapabilitiesUpdateCount = 0
        }
    }

    // MARK: - Internal Queries

    private func querySummary() -> CraneHostSummary? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_SUMMARY.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readHostSummary()
    }
}
