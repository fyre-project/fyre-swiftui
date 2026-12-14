import CCraneMock
import Foundation
import Synchronization

/// Errors raised by ``ProgrammaticMockHost`` lifecycle operations.
public enum ProgrammaticMockHostError: Error, Sendable, Equatable, CustomStringConvertible {
    case hostShutDown

    public var description: String {
        switch self {
        case .hostShutDown:
            return "ProgrammaticMockHost has been shut down; call start() before creating new tabs."
        }
    }
}

/// Tier 1 deterministic mock implementation of ``FyreEngineHost`` for unit and integration tests,
/// backed by the shared Zig `crane-mock` engine (`CRANE_HOST_MODE_PROGRAMMATIC`) for thread-safe
/// tab lifecycle, monotonic sequence allocation, FIFO event delivery, and recording queries.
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
        case navigate(url: URL)
        case reload
        case goBack
        case goForward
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

    public enum LifecycleEvent: Sendable, Equatable {
        case hostStart
        case devToolsStart(FyreDevToolsOptions)
        case devToolsStop
        case hostShutdown
    }

    private struct SwiftState: Sendable {
        var customImageResourceFetcher: (any FyreImageResourceFetcher)?
        var customFontResourceFetcher: (any FyreFontResourceFetcher)?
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
        var prefsBaseline: Int = 0
        var memoryBaseline: Int = 0
        var resyncBaseline: UInt64 = 0
        var layoutBaseline: UInt64 = 0
        var flushBaseline: UInt64 = 0
        var profileHistoryCache: [FyreClientProfile] = []
    }

    private static let fallbackURL = URL(string: "about:blank")!

    private final class CapabilityHookBox: @unchecked Sendable {
        let hook: FyreCapabilityInvokeHook
        init(_ hook: @escaping FyreCapabilityInvokeHook) { self.hook = hook }
    }

    private final class NativeFunctionHookBox: @unchecked Sendable {
        let hook: FyreNativeFunctionInvokeHook
        init(_ hook: @escaping FyreNativeFunctionInvokeHook) { self.hook = hook }
    }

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

    private static let cDestroyCapabilityHookBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<CapabilityHookBox>.fromOpaque(ctx).release()
    }

    private static let cDestroyNativeFunctionHookBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<NativeFunctionHookBox>.fromOpaque(ctx).release()
    }

    private static let cCapabilityInvokeCallback: crane_capability_invoke_fn = { ctx, capIDBytes, methodBytes, payloadBytes in
        guard let ctx else { return crane_owned_bytes_t(ptr: nil, len: 0) }
        let box = Unmanaged<CapabilityHookBox>.fromOpaque(ctx).takeUnretainedValue()
        let capabilityID = craneBytesToString(capIDBytes)
        let method = craneBytesToString(methodBytes)
        let payload = craneBytesToData(payloadBytes)
        let hook = box.hook
        let resultData = runAsyncBridgeForC(fallback: Data()) {
            await hook(capabilityID, method, payload)
        }
        return makeCraneOwnedBytes(from: resultData)
    }

    private static let cNativeFunctionInvokeCallback: crane_native_function_fn = { ctx, tabID, nodeID, nameBytes, argBytes in
        guard let ctx else { return crane_owned_bytes_t(ptr: nil, len: 0) }
        let box = Unmanaged<NativeFunctionHookBox>.fromOpaque(ctx).takeUnretainedValue()
        let functionName = craneBytesToString(nameBytes)
        let argumentJSON = craneBytesToData(argBytes)
        let hook = box.hook
        let resultData = runAsyncBridgeForC(fallback: Data()) {
            await hook(tabID, nodeID, functionName, argumentJSON)
        }
        return makeCraneOwnedBytes(from: resultData)
    }

    private static let cEventCallback: crane_mock_event_fn = { ctx, kind, tabID, payload in
        guard let ctx else { return }
        let relay = Unmanaged<EventRelayBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let delegate = relay.delegate else { return }
        var decoder = CraneWireDecoder(bytes: payload)

        switch kind {
        case UInt32(CRANE_EVENT_RENDER_COMMIT.rawValue):
            if let commit = try? decoder.readRenderCommit() {
                delegate.hostDidEmitCommit(commit)
            }
        case UInt32(CRANE_EVENT_NAVIGATION.rawValue):
            if let nav = try? decoder.readNavigationEvent() {
                delegate.hostDidEmitNavigation(nav)
            }
        case UInt32(CRANE_EVENT_DIALOG_REQUEST.rawValue):
            if let req = try? decoder.readDialogRequest() {
                delegate.hostDidRequestDialog(req)
            }
        case UInt32(CRANE_EVENT_CONSOLE.rawValue):
            if let (level, message) = try? decoder.readConsolePayload() {
                delegate.hostDidEmitConsole(level: level, message: message)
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

    public var delegate: (any FyreHostDelegate)? {
        get { eventRelay.delegate }
        set { eventRelay.delegate = newValue }
    }

    public var imageResourceFetcher: (any FyreImageResourceFetcher)? {
        get { swiftState.withLock { $0.customImageResourceFetcher } }
        set {
            let evicted: (any FyreImageResourceFetcher)? = swiftState.withLock { state in
                let old = state.customImageResourceFetcher
                state.customImageResourceFetcher = newValue
                return old
            }
            withExtendedLifetime(evicted) {}
        }
    }

    public var fontResourceFetcher: (any FyreFontResourceFetcher)? {
        get { swiftState.withLock { $0.customFontResourceFetcher } }
        set {
            let evicted: (any FyreFontResourceFetcher)? = swiftState.withLock { state in
                let old = state.customFontResourceFetcher
                state.customFontResourceFetcher = newValue
                return old
            }
            withExtendedLifetime(evicted) {}
        }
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

    public func createTab(initialURL: URL?, geometry: GeometrySnapshot) async throws -> FyreTabID {
        var tabID: crane_tab_id = 0
        let status: crane_mock_status
        if let initialURL {
            status = withCraneBytes(initialURL.absoluteString) { urlBytes in
                crane_mock_host_create_tab(handle, urlBytes, &tabID)
            }
        } else {
            status = crane_mock_host_create_tab(handle, crane_bytes_t(ptr: nil, len: 0), &tabID)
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
            return state.geometrySnapshots.updateValue(geometry, forKey: tabID)
        }
        withExtendedLifetime(replacedGeometry) {}
        return tabID
    }

    public func closeTab(_ tabID: FyreTabID) async {
        let evictedGeometry: GeometrySnapshot? = swiftState.withLock { state in
            state.openTabSet.remove(tabID)
            state.initialURLs.removeValue(forKey: tabID)
            state.visibilityByTab.removeValue(forKey: tabID)
            state.viewportByTab.removeValue(forKey: tabID)
            state.cssEnvByTab.removeValue(forKey: tabID)
            return state.geometrySnapshots.removeValue(forKey: tabID)
        }
        crane_mock_host_close_tab(handle, tabID)
        withExtendedLifetime(evictedGeometry) {}
    }

    public func navigate(tabID: FyreTabID, url: URL) async {
        withCraneBytes(url.absoluteString) { urlBytes in
            crane_mock_host_navigate(handle, tabID, urlBytes)
        }
    }

    public func reload(tabID: FyreTabID) async {
        crane_mock_host_reload(handle, tabID)
    }

    public func goBack(tabID: FyreTabID) async {
        crane_mock_host_go_history(handle, tabID, -1)
    }

    public func goForward(tabID: FyreTabID) async {
        crane_mock_host_go_history(handle, tabID, 1)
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

    public func setPreferences(_ preferences: FyreUserPreferences) async {
        var encoder = CraneWireEncoder(capacity: 16)
        encoder.writeUserPreferences(preferences)
        withCraneBytes(encoder.bytes) { prefsBytes in
            crane_mock_host_set_preferences(handle, prefsBytes)
        }
    }

    public func setClientProfile(_ profile: FyreClientProfile) async {
        let shouldRecord = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            state.profileHistoryCache.append(profile)
            return true
        }
        guard shouldRecord else { return }
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(profile)
        withCraneBytes(encoder.bytes) { profBytes in
            crane_mock_host_set_client_profile(handle, profBytes)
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
        let status = withCraneBytes(encoder.bytes) { manifestBytes in
            crane_mock_host_register_dialect_manifest(handle, manifestBytes)
        }
        guard status == CRANE_MOCK_OK else {
            throw mapCraneStatusError(status, context: "registerDialectManifest(\(manifest.dialect))")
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

    public func setCapabilityInvokeHook(_ hook: FyreCapabilityInvokeHook?) async {
        if let hook {
            let rawCtx = Unmanaged.passRetained(CapabilityHookBox(hook)).toOpaque()
            crane_mock_host_set_capability_hook(
                handle,
                Self.cCapabilityInvokeCallback,
                rawCtx,
                Self.cDestroyCapabilityHookBox
            )
        } else {
            crane_mock_host_set_capability_hook(handle, nil, nil, nil)
        }
    }

    public func invokeCapability(id: String, method: String, payloadJSON: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var outResult = crane_owned_bytes_t()
                let status = withCraneBytes(id) { idBytes in
                    withCraneBytes(method) { methodBytes in
                        withCraneBytes(payloadJSON) { payloadBytes in
                            crane_mock_host_invoke_capability(
                                self.handle,
                                idBytes,
                                methodBytes,
                                payloadBytes,
                                &outResult
                            )
                        }
                    }
                }
                defer { crane_bytes_free(outResult) }
                guard status == CRANE_MOCK_OK else {
                    continuation.resume(
                        throwing: mapCraneStatusError(status, context: "invokeCapability(\(id).\(method))")
                    )
                    return
                }
                continuation.resume(returning: craneOwnedBytesToData(outResult))
            }
        }
    }

    public func setNativeFunctionInvokeHook(_ hook: FyreNativeFunctionInvokeHook?) async {
        if let hook {
            let rawCtx = Unmanaged.passRetained(NativeFunctionHookBox(hook)).toOpaque()
            crane_mock_host_set_native_function_hook(
                handle,
                Self.cNativeFunctionInvokeCallback,
                rawCtx,
                Self.cDestroyNativeFunctionHookBox
            )
        } else {
            crane_mock_host_set_native_function_hook(handle, nil, nil, nil)
        }
    }

    public func invokeNativeFunction(
        tabID: FyreTabID,
        nodeID: FyreNodeID,
        name: String,
        argumentJSON: Data
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var outResult = crane_owned_bytes_t()
                let status = withCraneBytes(name) { nameBytes in
                    withCraneBytes(argumentJSON) { argBytes in
                        crane_mock_host_invoke_native_function(
                            self.handle,
                            tabID,
                            nodeID,
                            nameBytes,
                            argBytes,
                            &outResult
                        )
                    }
                }
                defer { crane_bytes_free(outResult) }
                guard status == CRANE_MOCK_OK else {
                    continuation.resume(
                        throwing: mapCraneStatusError(
                            status,
                            tabID: tabID,
                            context: "invokeNativeFunction(\(name))"
                        )
                    )
                    return
                }
                continuation.resume(returning: craneOwnedBytesToData(outResult))
            }
        }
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
        return all[baseline...].compactMap { item -> RecordedNavigation? in
            switch item.action {
            case let .navigate(urlStr):
                return RecordedNavigation(tabID: item.tabID, action: .navigate(url: URL(string: urlStr) ?? Self.fallbackURL))
            case .reload:
                return RecordedNavigation(tabID: item.tabID, action: .reload)
            case let .goHistory(delta):
                if delta < 0 {
                    return RecordedNavigation(tabID: item.tabID, action: .goBack)
                } else if delta > 0 {
                    return RecordedNavigation(tabID: item.tabID, action: .goForward)
                }
                return nil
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

    public var preferencesHistory: [FyreUserPreferences] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_PREFS.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let all = try? decoder.readRecordedPrefs() else { return [] }
        let baseline = swiftState.withLock { $0.prefsBaseline }
        guard baseline < all.count else { return [] }
        return Array(all[baseline...])
    }

    public var clientProfileHistory: [FyreClientProfile] {
        swiftState.withLock { $0.profileHistoryCache }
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
    public func emitOps(tabID: FyreTabID, ops: [RenderOp], sequence: UInt64? = nil) -> RenderCommit {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeRenderOps(ops)
        var outCommitWire = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { opsBytes in
            crane_mock_host_emit_ops(
                handle,
                tabID,
                opsBytes,
                sequence != nil,
                sequence ?? 0,
                &outCommitWire
            )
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

    public func emitConsole(level: FyreConsoleLevel, message: String) {
        let lvl: UInt8
        switch level {
        case .debug: lvl = 0
        case .log: lvl = 1
        case .info: lvl = 2
        case .warning: lvl = 3
        case .error: lvl = 4
        }
        withCraneBytes(message) { msgBytes in
            crane_mock_host_emit_console(handle, lvl, msgBytes)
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
                state.prefsBaseline = Int(summary.recordedPrefsCount)
                state.memoryBaseline = Int(summary.recordedMemoryCount)
                state.resyncBaseline = summary.resyncRequestCount
                state.layoutBaseline = summary.layoutUpdateCount
                state.flushBaseline = summary.flushStorageCount
            }
            state.recordedDevToolsStarts.removeAll()
            state.devToolsStopCount = 0
            state.lifecycleTrace.removeAll()
            state.profileHistoryCache.removeAll()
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
