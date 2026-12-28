import CCraneMock
import Foundation
import Synchronization
import FyreBridge

/// Error raised by ``LocalVMLParser`` when a text is not a VML document.
enum LocalVMLParseError: Error, Sendable, Equatable, CustomStringConvertible {
    case emptyInput
    case invalidUTF8
    case parseError(message: String, line: Int, column: Int)
    case missingRootElement

    var description: String {
        switch self {
        case .emptyInput:
            return "VML input is empty."
        case .invalidUTF8:
            return "VML input could not be encoded as UTF-8."
        case let .parseError(message, line, column):
            return "VML parse error at line \(line), column \(column): \(message)"
        case .missingRootElement:
            return "VML document did not contain a root element."
        }
    }
}

/// Errors raised by ``LocalVMLMockHost`` lifecycle operations.
enum LocalVMLHostError: Error, Sendable, Equatable, CustomStringConvertible {
    case hostShutDown

    var description: String {
        switch self {
        case .hostShutDown:
            return "LocalVMLMockHost has been shut down; call start() before creating new tabs."
        }
    }
}

/// Strict case-sensitive parser delegating VML parsing to `crane_vml_parse` in `CCraneMock`.
enum LocalVMLParser {
    /// Parses a VML string into a `.document` root ``FyreSubtreeNode``.
    ///
    /// Preserves exact casing for all tag names and attribute keys. `manifest` says which elements have a value, and in
    /// which attribute. Without it, none has a ``FyreControlState``.
    static func parse(
        _ vml: String, manifest: FyreDialectManifest? = nil, startingNodeID: inout FyreNodeID
    ) throws -> FyreSubtreeNode {
        var cursor = startingNodeID
        var outWire = crane_owned_bytes_t()
        var outErr = crane_owned_bytes_t()
        var errLine: UInt32 = 0
        var errCol: UInt32 = 0
        var manifestEncoder = CraneWireEncoder()
        if let manifest { manifestEncoder.writeDialectManifest(manifest) }
        let status = withCraneBytes(vml) { vmlBytes in
            withCraneBytes(manifestEncoder.bytes) { manifestBytes in
                crane_vml_parse_ex(vmlBytes, manifestBytes, &cursor, false, &outWire, &outErr, &errLine, &errCol)
            }
        }
        defer {
            crane_bytes_free(outWire)
            crane_bytes_free(outErr)
        }

        guard status == CRANE_MOCK_OK else {
            let errMsg = craneOwnedBytesToString(outErr)
            if errMsg == "Empty VML document" || errMsg.hasSuffix(": Empty VML document") {
                throw LocalVMLParseError.emptyInput
            }
            throw LocalVMLParseError.parseError(
                message: errMsg.isEmpty ? "Malformed VML document" : errMsg,
                line: Int(errLine),
                column: Int(errCol)
            )
        }

        var decoder = CraneWireDecoder(owned: outWire)
        guard let root = try? decoder.readSubtreeNode() else {
            throw LocalVMLParseError.parseError(
                message: "Failed to decode VML subtree wire buffer",
                line: 0,
                column: 0
            )
        }
        startingNodeID = cursor
        return root
    }
}

/// Strictly iterative, deterministic VML serializer delegating to `crane_vml_serialize` in `CCraneMock`.
enum LocalVMLSerializer {
    /// Serializes `node` back into canonical, deterministic VML markup.
    static func serialize(_ node: FyreSubtreeNode) -> String {
        var encoder = CraneWireEncoder(capacity: 512)
        encoder.writeSubtreeNode(node)
        var outVML = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { wireBytes in
            crane_vml_serialize(wireBytes, &outVML)
        }
        defer { crane_bytes_free(outVML) }
        guard status == CRANE_MOCK_OK else {
            return ""
        }
        return craneOwnedBytesToString(outVML)
    }
}

// MARK: - LocalVMLMockHost (Backed by CCraneMock `crane_mock_host_t`)

/// The engine `crane-mock`, with pages that the app gives it.
///
/// It stands in for the real engine, and also for the server: it reads pages and stylesheets, follows links, sends forms to the routes of the
/// app, and keeps the history. It runs no scripts.
public final class LocalVMLMockHost: FyreEngineHost, @unchecked Sendable {
    /// Stands in for a server. Without a page and with a status such as 404, the navigation fails. With 204, nothing changes.
    public typealias RouteHandler = @Sendable (FyreRouteRequest) -> FyreRouteResponse
    public typealias InputHandler = @Sendable (LocalVMLMockHost, FyreTabID, FyreInputEvent) -> Void
    public typealias DialogResponseHandler = @Sendable (LocalVMLMockHost, UInt64, FyreDialogResponse) -> Void
    public typealias CallResponseHandler = @Sendable (LocalVMLMockHost, UInt64, FyreCallResponse) -> Void
    /// Gets the profile of a tab. Tab `0` stands for all tabs that open later.
    public typealias ClientProfileHandler = @Sendable (LocalVMLMockHost, FyreTabID, FyreClientProfile) -> Void

    private static let fallbackURL = URL(string: "about:blank")!

    private struct SwiftState: Sendable {
        var capabilities: [String: any FyreCapabilityProvider] = [:]
        var inputHandlers: [InputHandler] = []
        var dialogResponseHandlers: [DialogResponseHandler] = []
        var callResponseHandlers: [CallResponseHandler] = []
        var clientProfileHandlers: [ClientProfileHandler] = []
        var dialogResponses: [UInt64: FyreDialogResponse] = [:]
        var clientProfile: FyreClientProfile = .currentSystemDefault()
        /// Where the pages of the app come from.
        var servers: [String] = []
        var isShutdown: Bool = false
    }

    /// Independently retained delegate relay box owned across the C handle lifetime so
    /// asynchronous/concurrent `on_event` callbacks can NEVER dereference a deallocating `LocalVMLMockHost`.
    private final class EventRelayBox: @unchecked Sendable {
        private struct RelayState: @unchecked Sendable {
            weak var delegate: (any FyreHostDelegate)?
            var openTabs: [FyreTabID: GeometrySnapshot] = [:]
        }

        private let storage = Mutex<RelayState>(RelayState())

        var delegate: (any FyreHostDelegate)? {
            get { storage.withLock { $0.delegate } }
            set { storage.withLock { $0.delegate = newValue } }
        }

        /// The geometry of a tab, as long as it is open.
        func geometry(of tabID: FyreTabID) -> GeometrySnapshot? { storage.withLock { $0.openTabs[tabID] } }

        /// Opens a tab, or closes it with `nil`. Returns the geometry from before, so that nobody frees it inside the lock.
        func setGeometry(_ geometry: GeometrySnapshot?, of tabID: FyreTabID) -> GeometrySnapshot? {
            storage.withLock { state in
                defer { state.openTabs[tabID] = geometry }
                return state.openTabs[tabID]
            }
        }

        func closeAllTabs() -> [FyreTabID: GeometrySnapshot] {
            storage.withLock { state in
                defer { state.openTabs = [:] }
                return state.openTabs
            }
        }

        func clear() {
            storage.withLock { $0.delegate = nil }
        }
    }

    private final class WeakHostBox: @unchecked Sendable {
        weak var host: LocalVMLMockHost?
        init(_ host: LocalVMLMockHost) { self.host = host }
    }

    private final class DynamicRouteBox: @unchecked Sendable {
        let handler: RouteHandler
        weak var host: LocalVMLMockHost?

        init(handler: @escaping RouteHandler, host: LocalVMLMockHost) {
            self.handler = handler
            self.host = host
        }
    }

    private final class ProbeBox: @unchecked Sendable {
        let probe: @Sendable (String) -> Bool
        init(_ probe: @escaping @Sendable (String) -> Bool) { self.probe = probe }
    }

    private final class PageEventBox: @unchecked Sendable {
        let handler: @Sendable (FyreTabID, String) -> Bool
        init(_ handler: @escaping @Sendable (FyreTabID, String) -> Bool) { self.handler = handler }
    }

    private let handle: OpaquePointer
    private let lifecycleLock = Mutex<Void>(())
    private let eventRelay: EventRelayBox
    private let retainedEventRelay: Unmanaged<EventRelayBox>
    private let swiftState: Mutex<SwiftState>

    // MARK: - C Trampolines

    private static let cEventCallback: crane_mock_event_fn = { ctx, kind, tabID, payload in
        guard let ctx else { return }
        let relay = Unmanaged<EventRelayBox>.fromOpaque(ctx).takeUnretainedValue()
        if kind == UInt32(CRANE_EVENT_TAB_DESTROYED.rawValue) { _ = relay.setGeometry(nil, of: tabID) }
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

    private static let cDynamicRouteCallback: crane_dynamic_route_fn = { ctx, requestWire in
        guard let ctx else { return crane_owned_bytes_t(ptr: nil, len: 0) }
        let box = Unmanaged<DynamicRouteBox>.fromOpaque(ctx).takeUnretainedValue()
        let fallbackProfile = box.host?.swiftState.withLock({ $0.clientProfile }) ?? .currentSystemDefault()
        var decoder = CraneWireDecoder(bytes: requestWire)
        // Without an answer, the engine reports that the server does not answer.
        guard let request = try? decoder.readRouteRequest(fallbackProfile: fallbackProfile) else {
            return crane_owned_bytes_t(ptr: nil, len: 0)
        }
        var encoder = CraneWireEncoder()
        encoder.writeRouteResponse(box.handler(request))
        return makeCraneOwnedBytes(from: encoder.bytes)
    }

    private static let cDestroyDynamicRouteBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<DynamicRouteBox>.fromOpaque(ctx).release()
    }

    private static let cDestroyWeakHostBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<WeakHostBox>.fromOpaque(ctx).release()
    }

    private static let cDestroyProbeBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<ProbeBox>.fromOpaque(ctx).release()
    }

    private static let cDestroyPageEventBox: crane_destroy_ctx_fn = { ctx in
        guard let ctx else { return }
        Unmanaged<PageEventBox>.fromOpaque(ctx).release()
    }

    private static let cPageEventCallback: crane_page_event_fn = { ctx, tabID, eventWire in
        guard let ctx else { return false }
        let box = Unmanaged<PageEventBox>.fromOpaque(ctx).takeUnretainedValue()
        var decoder = CraneWireDecoder(bytes: eventWire)
        return (try? decoder.readString()).map { box.handler(tabID, $0) } ?? false
    }

    private static let cProbeCallback: crane_supports_probe_fn = { ctx, stmtBytes in
        guard let ctx else { return false }
        let box = Unmanaged<ProbeBox>.fromOpaque(ctx).takeUnretainedValue()
        return box.probe(craneBytesToString(stmtBytes))
    }

    private static let cInputHookCallback: crane_input_hook_fn = { ctx, tabID, inputWire in
        guard let ctx else { return }
        let box = Unmanaged<WeakHostBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let host = box.host else { return }
        var decoder = CraneWireDecoder(bytes: inputWire)
        guard let event = try? decoder.readInputEvent() else { return }
        for handler in host.swiftState.withLock({ $0.inputHandlers }) {
            guard host.eventRelay.geometry(of: tabID) != nil else { break }
            handler(host, tabID, event)
        }
    }

    private static let cDialogHookCallback: crane_dialog_hook_fn = { ctx, requestID, respWire in
        guard let ctx else { return }
        let box = Unmanaged<WeakHostBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let host = box.host else { return }
        var decoder = CraneWireDecoder(bytes: respWire)
        guard let response = try? decoder.readDialogResponse() else { return }
        let handlers = host.swiftState.withLock { state -> [DialogResponseHandler] in
            guard !state.isShutdown else { return [] }
            return state.dialogResponseHandlers
        }
        for handler in handlers {
            let alive = host.swiftState.withLock { !$0.isShutdown }
            guard alive else { break }
            handler(host, requestID, response)
        }
    }

    private static let cCallHookCallback: crane_call_hook_fn = { ctx, callID, responseWire in
        guard let ctx else { return }
        let box = Unmanaged<WeakHostBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let host = box.host else { return }
        var decoder = CraneWireDecoder(bytes: responseWire)
        guard let response = try? decoder.readCallResponse() else { return }
        for handler in host.swiftState.withLock({ $0.callResponseHandlers }) {
            handler(host, callID, response)
        }
    }

    private static let cProfileHookCallback: crane_profile_hook_fn = { ctx, tabID, profileWire in
        guard let ctx else { return }
        let box = Unmanaged<WeakHostBox>.fromOpaque(ctx).takeUnretainedValue()
        guard let host = box.host else { return }
        var decoder = CraneWireDecoder(bytes: profileWire)
        let fallback = host.swiftState.withLock { $0.clientProfile }
        let profile: FyreClientProfile
        if let wireProfile = try? decoder.readWireClientProfile() {
            profile = FyreAcceptHeader.hydrateProfile(from: wireProfile, fallback: fallback)
        } else {
            profile = fallback
        }
        let handlers = host.swiftState.withLock { state -> [ClientProfileHandler] in
            guard !state.isShutdown else { return [] }
            return state.clientProfileHandlers
        }
        for handler in handlers {
            let alive = host.swiftState.withLock { !$0.isShutdown }
            guard alive else { break }
            handler(host, tabID, profile)
        }
    }

    // MARK: - Initialization & Lifecycle

    public init() {
        let initialProfile = FyreClientProfile.currentSystemDefault()
        var initialState = SwiftState()
        initialState.clientProfile = initialProfile
        self.swiftState = Mutex(initialState)

        let created: OpaquePointer? = withCraneBytes("swiftui") { dialectBytes in
            var opts = crane_mock_host_options_t(
                struct_size: UInt32(MemoryLayout<crane_mock_host_options_t>.size),
                mode: UInt32(CRANE_HOST_MODE_LOCAL_VML.rawValue),
                dialect: dialectBytes,
                on_event: nil,
                event_ctx: nil
            )
            return crane_mock_host_create(&opts)
        }
        guard let ptr = created else {
            fatalError("crane_mock_host_create failed to allocate LocalVMLMockHost")
        }
        self.handle = ptr
        let relay = EventRelayBox()
        self.eventRelay = relay
        self.retainedEventRelay = Unmanaged.passRetained(relay)

        // Install event callback using the independently retained EventRelayBox & push initial profile.
        crane_mock_host_set_delegate(handle, Self.cEventCallback, retainedEventRelay.toOpaque())
        pushClientProfileToCrane(initialProfile, tabID: 0)
    }

    deinit {
        eventRelay.clear()
        lifecycleLock.withLock { _ in
            crane_mock_host_set_delegate(handle, nil, nil)
            crane_mock_host_shutdown(handle)
            crane_mock_host_destroy(handle)
        }
        // Safe to release only after `crane_mock_host_destroy` has quiesced all in-flight callbacks.
        retainedEventRelay.release()
    }

    private func pushClientProfileToCrane(_ profile: FyreClientProfile, tabID: FyreTabID) {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(profile)
        withCraneBytes(encoder.bytes) { bytes in
            crane_mock_host_set_client_profile(handle, tabID, bytes)
        }
    }

    // MARK: - Route, Input & Dialog Registration

    /// Registers static VML content for `path` (e.g. `"/home"` or a full URL string).
    public func registerRoute(_ path: String, vml: String) {
        _ = withCraneBytes(path) { pathBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_register_route(handle, pathBytes, vmlBytes, false)
            }
        }
    }

    /// Registers what a server answers for `path`. A page of the app itself can come from here, too:
    ///
    /// ```swift
    /// host.registerDynamicRoute("/today") { _ in .vml("<Text>\(Date.now.formatted())</Text>") }
    ///
    /// host.registerDynamicRoute("/account") { request in
    ///     let mail = request.formData.first { $0.name == "mail" }?.value ?? ""
    ///     guard mail.contains("@") else { return .vml(accountPage(problem: "Mail"), status: 422) }
    ///     return .redirect(to: "/welcome")
    /// }
    /// ```
    public func registerDynamicRoute(_ path: String, handler: @escaping RouteHandler) {
        registerDynamicRoute(path, isOfflineCached: false, handler: handler)
    }

    private func registerDynamicRoute(_ path: String, isOfflineCached: Bool, handler: @escaping RouteHandler) {
        let box = DynamicRouteBox(handler: handler, host: self)
        let rawCtx = Unmanaged.passRetained(box).toOpaque()
        _ = withCraneBytes(path) { pathBytes in
            crane_mock_host_register_dynamic_route(
                handle,
                pathBytes,
                Self.cDynamicRouteCallback,
                rawCtx,
                Self.cDestroyDynamicRouteBox,
                isOfflineCached
            )
        }
    }

    /// Registers static VML content for `pathOrURL` that succeeds even while ``isSimulatedOffline`` is `true`.
    public func registerOfflineCachedRoute(_ pathOrURL: String, vml: String) {
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_register_route(handle, pathBytes, vmlBytes, true)
            }
        }
    }

    /// Registers a page that is there without a network, too. The data of a form never gets its answer from a cache.
    public func registerDynamicOfflineCachedRoute(_ pathOrURL: String, handler: @escaping RouteHandler) {
        registerDynamicRoute(pathOrURL, isOfflineCached: true, handler: handler)
    }

    /// Registers a deterministic failing route for `pathOrURL`.
    public func registerFailingRoute(
        _ pathOrURL: String,
        statusCode: Int? = nil,
        message: String,
        isOffline: Bool = false
    ) {
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(message) { msgBytes in
                crane_mock_host_register_failing_route(
                    handle,
                    pathBytes,
                    statusCode != nil,
                    Int32(clamping: statusCode ?? 0),
                    msgBytes,
                    isOffline
                )
            }
        }
    }

    /// From now on, the images, fonts, 3D models and videos that no route has come from the network. The engine still checks each address, and
    /// each redirect. A page itself never comes from there, because this engine has neither its scripts nor its cookies.
    ///
    /// This is for an app that has no other engine. The requests carry no cookies, and nothing stays for the next one. A server whose name
    /// leads into the network of the user gets no request.
    public func registerNetwork() { registerNetwork(MockNetwork(host: self)) }

    func registerNetwork(_ network: MockNetwork) {
        registerDynamicRoute("*") { [weak self] request in
            // Only a page has to be VML.
            guard !request.accept.rawHeader.contains("+vml") else {
                self?.emitConsole(level: .error, message: """
                \(request.url.absoluteString) does not load: a page from a server needs Crane. `registerNetwork()` only loads the images, fonts, \
                3D models and videos of a page.
                """)
                return FyreRouteResponse(status: 501, contentType: "")
            }
            network.load(request, forPagesFrom: self?.swiftState.withLock(\.servers) ?? [])
            return .later
        }
    }

    // MARK: - VSS Stylesheet Registration

    /// Registers a static VSS stylesheet for `pathOrURL`.
    public func registerStylesheet(
        _ pathOrURL: String,
        vss: String,
        contentType: String = "text/swiftui+vss"
    ) {
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(contentType) { ctBytes in
                withCraneBytes(vss) { bodyBytes in
                    crane_mock_host_register_stylesheet(handle, pathBytes, ctBytes, bodyBytes, false)
                }
            }
        }
    }

    /// Registers an offline-cached VSS stylesheet served even while ``isSimulatedOffline`` is `true`.
    public func registerOfflineCachedStylesheet(
        _ pathOrURL: String,
        vss: String,
        contentType: String = "text/swiftui+vss"
    ) {
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(contentType) { ctBytes in
                withCraneBytes(vss) { bodyBytes in
                    crane_mock_host_register_stylesheet(handle, pathBytes, ctBytes, bodyBytes, true)
                }
            }
        }
    }

    /// Registers a deterministic failing VSS stylesheet for `pathOrURL`.
    public func registerFailingStylesheet(
        _ pathOrURL: String,
        statusCode: Int? = nil,
        message: String
    ) {
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(message) { msgBytes in
                crane_mock_host_register_failing_stylesheet(
                    handle,
                    pathBytes,
                    Int32(clamping: statusCode ?? 0),
                    msgBytes
                )
            }
        }
    }

    /// Unregisters any online, offline-cached, or failing VSS stylesheet for `pathOrURL`.
    public func unregisterStylesheet(_ pathOrURL: String) {
        withCraneBytes(pathOrURL) { pathBytes in
            crane_mock_host_unregister_stylesheet(handle, pathBytes)
        }
    }

    /// Toggles simulated network offline mode on this mock host.
    public func setSimulatedOffline(_ offline: Bool) {
        crane_mock_host_set_simulated_offline(handle, offline)
    }

    /// Moves the clock of the engine forward. It counts a tap for five seconds when a page wants to open the browser.
    public func advanceClock(by duration: Duration) {
        crane_mock_host_advance_clock(handle, UInt64(max(0, duration / .milliseconds(1))))
    }

    /// Says what time it is for the engine, which is what `now` means as the date of a control. From then on, the time only
    /// passes with ``advanceClock(by:)``.
    public func setTime(_ time: Date) {
        crane_mock_host_set_time(handle, Int64(time.timeIntervalSince1970))
    }

    /// Whether simulated network offline mode is currently active.
    public var isSimulatedOffline: Bool {
        crane_mock_host_is_simulated_offline(handle)
    }

    /// History of ``FyreReachabilityState`` snapshots delivered to ``setNetworkReachability(_:)``.
    public var recordedReachabilityStates: [FyreReachabilityState] {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_RECORDED_REACHABILITY.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return [] }
        var decoder = CraneWireDecoder(owned: outWire)
        return (try? decoder.readRecordedReachability()) ?? []
    }

    /// Delivers a ``FyreConnectionState`` transition for `tabID` through the host's FIFO queue.
    public func simulateConnectionState(tabID: FyreTabID, state connectionState: FyreConnectionState) {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeConnectionState(tabID: tabID, state: connectionState)
        withCraneBytes(encoder.bytes) { stateBytes in
            crane_mock_host_simulate_connection_state(handle, tabID, stateBytes)
        }
    }

    /// Delivers a structured ``FyreNavigationFailure`` for `tabID` through the host's FIFO queue.
    public func emitNavigationFailure(tabID: FyreTabID, failure: FyreNavigationFailure) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeNavigationFailure(tabID: tabID, failure: failure)
        withCraneBytes(encoder.bytes) { failBytes in
            crane_mock_host_emit_navigation_failure(handle, tabID, failBytes)
        }
    }

    /// Registers a handler that hears of the profile with which a tab opens, and of each one that
    /// ``setClientProfile(_:tabID:)`` changes. The host calls it outside of its lock.
    public func onClientProfileChanged(_ handler: @escaping ClientProfileHandler) {
        let shouldInstall = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            let wasEmpty = state.clientProfileHandlers.isEmpty
            state.clientProfileHandlers.append(handler)
            return wasEmpty
        }
        if shouldInstall {
            let rawCtx = Unmanaged.passRetained(WeakHostBox(self)).toOpaque()
            crane_mock_host_set_profile_hook(handle, Self.cProfileHookCallback, rawCtx, Self.cDestroyWeakHostBox)
        }
    }

    /// Registers an interactive input handler notified whenever `dispatchInput` is invoked.
    public func onInput(_ handler: @escaping @Sendable (LocalVMLMockHost, FyreTabID, FyreInputEvent) -> Void) {
        let shouldInstall = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            let wasEmpty = state.inputHandlers.isEmpty
            state.inputHandlers.append(handler)
            return wasEmpty
        }
        if shouldInstall {
            let rawCtx = Unmanaged.passRetained(WeakHostBox(self)).toOpaque()
            crane_mock_host_set_input_hook(handle, Self.cInputHookCallback, rawCtx, Self.cDestroyWeakHostBox)
        }
    }

    /// Registers a handler notified outside the host lock whenever `respondToDialog` is invoked.
    public func onDialogResponse(_ handler: @escaping @Sendable (LocalVMLMockHost, UInt64, FyreDialogResponse) -> Void) {
        let shouldInstall = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            let wasEmpty = state.dialogResponseHandlers.isEmpty
            state.dialogResponseHandlers.append(handler)
            return wasEmpty
        }
        if shouldInstall {
            let rawCtx = Unmanaged.passRetained(WeakHostBox(self)).toOpaque()
            crane_mock_host_set_dialog_hook(handle, Self.cDialogHookCallback, rawCtx, Self.cDestroyWeakHostBox)
        }
    }

    /// Registers a handler that gets the answer to each call, as the page would.
    public func onCallResponse(_ handler: @escaping CallResponseHandler) {
        let shouldInstall = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            let wasEmpty = state.callResponseHandlers.isEmpty
            state.callResponseHandlers.append(handler)
            return wasEmpty
        }
        if shouldInstall {
            let rawCtx = Unmanaged.passRetained(WeakHostBox(self)).toOpaque()
            crane_mock_host_set_call_hook(handle, Self.cCallHookCallback, rawCtx, Self.cDestroyWeakHostBox)
        }
    }

    // MARK: - Live Mutations & Direct VML Loading

    /// Iteratively checks whether `root` contains duplicate intra-subtree node IDs without
    /// expanding shared Swift value DAGs (such as a 32-level binary DAG).
    private static func subtreeHasDuplicateNodeIDs(_ root: FyreSubtreeNode) -> Bool {
        var seen: Set<FyreNodeID> = []
        var stack: [FyreSubtreeNode] = [root]
        while let node = stack.popLast() {
            guard seen.insert(node.id).inserted else {
                return true
            }
            for child in node.children {
                stack.append(child)
            }
        }
        return false
    }

    /// Emits a ``RenderCommit`` containing `ops` for `tabID` and updates the cached document tree.
    @discardableResult
    public func emitOps(tabID: FyreTabID, ops: [RenderOp], animation: String? = nil) -> RenderCommit {
        // Guard before linear encoding: Swift `FyreSubtreeNode` structs can share
        // child arrays to form exponential DAGs (e.g. 32-level binary DAG = 8.5B virtual nodes).
        // `MutableTree` atomically rejects any `.resetDocument`/`.insertSubtree` containing
        // duplicate intra-subtree node IDs without mutating the tree or advancing `nextNodeID`,
        // so filter those invalid ops out before serializing onto the wire.
        let wireOps = ops.filter { op in
            switch op {
            case let .resetDocument(document):
                return !Self.subtreeHasDuplicateNodeIDs(document.root)
            case let .insertSubtree(_, _, node):
                return !Self.subtreeHasDuplicateNodeIDs(node)
            default:
                return true
            }
        }
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeRenderOps(wireOps)
        var outCommitWire = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { opsBytes in
            withCraneBytes(animation ?? "") { animationBytes in
                crane_mock_host_emit_ops(handle, tabID, opsBytes, animationBytes, false, 0, &outCommitWire)
            }
        }
        defer { crane_bytes_free(outCommitWire) }
        guard status == CRANE_MOCK_OK else {
            return RenderCommit(tabID: tabID, sequence: 0, ops: [])
        }
        var decoder = CraneWireDecoder(owned: outCommitWire)
        return (try? decoder.readRenderCommit()) ?? RenderCommit(tabID: tabID, sequence: 0, ops: [])
    }

    /// Parses `vml`, records a history entry, emits a `resetDocument` commit, and emits a navigation event.
    @discardableResult
    public func loadVML(
        _ vml: String,
        into tabID: FyreTabID,
        url: URL? = nil,
        presentationHint: FyrePresentationHint? = nil
    ) -> RenderCommit? {
        let urlStr = (url ?? Self.fallbackURL).absoluteString
        var outCommitWire = crane_owned_bytes_t()
        let status = withCraneBytes(urlStr) { urlBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_load_vml_ex(handle, tabID, urlBytes, vmlBytes, presentationHint.number, &outCommitWire)
            }
        }
        defer { crane_bytes_free(outCommitWire) }
        guard status == CRANE_MOCK_OK, outCommitWire.len > 0 else {
            return nil
        }
        var decoder = CraneWireDecoder(owned: outCommitWire)
        return try? decoder.readRenderCommit()
    }

    public func emitDialog(_ request: FyreDialogRequest) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeDialogRequest(request)
        withCraneBytes(encoder.bytes) { dialogBytes in
            crane_mock_host_emit_dialog(handle, dialogBytes)
        }
    }

    /// Lets a page make a call. ``onCallResponse(_:)`` gets the answer.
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

    /// What has become of the bytes for ``sendBody(_:ending:to:)`` or ``sendAnswer(_:to:)``.
    public enum SentBody: Sendable, Equatable {
        case sent
        /// The client has not said yet where the file goes, or the answer itself has not come yet. The engine takes nothing. Send it again.
        case later
        /// Nobody wants it any more.
        case closed

        fileprivate init(_ result: crane_send_result) {
            self = switch result {
            case CRANE_SENT: .sent
            case CRANE_SEND_LATER: .later
            default: .closed
            }
        }
    }

    /// Sends the next bytes of an answer whose ``FyreRouteResponse/ending`` is ``FyreRouteResponse/Ending/moreFollows``.
    @discardableResult
    public func sendBody(
        _ bytes: Data, ending: FyreRouteResponse.Ending = .complete, to requestID: UInt64
    ) -> SentBody {
        SentBody(withCraneBytes(bytes) { crane_mock_host_send_body(handle, requestID, $0, ending.rawValue) })
    }

    /// Sends the answer to a request for which a route has returned ``FyreRouteResponse/later``. It can come on any thread. Without an
    /// answer, the server does not answer after all.
    @discardableResult
    public func sendAnswer(_ answer: FyreRouteResponse?, to requestID: UInt64) -> SentBody {
        var encoder = CraneWireEncoder()
        if let answer { encoder.writeRouteResponse(answer) }
        return SentBody(withCraneBytes(encoder.bytes) { crane_mock_host_send_answer(handle, requestID, $0) })
    }

    /// From now on, the disk has only room for this many bytes.
    public func setDiskSpace(_ bytes: UInt64) {
        crane_mock_host_set_disk_space(handle, bytes)
    }

    /// Runs a method of an element as a script of the page does, or one of the window such as `location.assign`. `crane_mock.h`
    /// lists them. Returns what the script gets.
    @discardableResult
    public func runScript(
        _ method: String, _ arguments: [String] = [], on nodeID: FyreNodeID = 0, in tabID: FyreTabID
    ) -> FyreCallResponse? {
        var encoder = CraneWireEncoder()
        encoder.writeStringList(arguments)
        var answer = crane_owned_bytes_t()
        defer { crane_bytes_free(answer) }
        withCraneBytes(method) { name in
            withCraneBytes(encoder.bytes) { _ = crane_mock_host_run_script(handle, tabID, nodeID, name, $0, &answer) }
        }
        var decoder = CraneWireDecoder(owned: answer)
        return try? decoder.readCallResponse()
    }

    /// Runs `handler` in the middle of each event that a page hears. So what ``runScript(_:_:on:in:)`` does there for `load`, a script
    /// does while its page still loads. It returns whether a script stops the event with `preventDefault()`.
    func onPageEvent(_ handler: @escaping @Sendable (FyreTabID, _ name: String) -> Bool) {
        let context = Unmanaged.passRetained(PageEventBox(handler)).toOpaque()
        crane_mock_host_set_event_hook(handle, Self.cPageEventCallback, context, Self.cDestroyPageEventBox)
    }

    /// Asks the client where the elements of `tabID` are.
    public func emitMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode) {
        crane_mock_host_emit_measure(handle, tabID, mode.rawValue)
    }

    /// Says whether the page of `tabID` needs to know where the pointer is, as if a script had started or stopped to listen.
    public func emitHover(tabID: FyreTabID, isWanted: Bool) {
        crane_mock_host_emit_hover(handle, tabID, isWanted)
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

    /// Emits a CSS `@font-face` declaration/payload to the attached renderer delegate.
    public func emitFontFace(_ payload: FyreFontFacePayload) {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeFontFacePayload(payload)
        withCraneBytes(encoder.bytes) { ffBytes in
            crane_mock_host_emit_font_face(handle, ffBytes)
        }
    }

    /// Reserves `count` unique non-zero `FyreNodeID`s from `tabID`'s monotonic node ID cursor.
    public func allocateNodeIDs(count: UInt64 = 1, in tabID: FyreTabID) -> FyreNodeID? {
        var baseID: crane_node_id = 0
        let status = crane_mock_host_allocate_node_ids(handle, tabID, count, &baseID)
        guard status == CRANE_MOCK_OK, baseID != 0 else {
            return nil
        }
        return baseID
    }

    /// Reserves a single unique non-zero `FyreNodeID` from `tabID`'s monotonic node ID cursor.
    public func allocateNodeID(in tabID: FyreTabID) -> FyreNodeID? {
        allocateNodeIDs(count: 1, in: tabID)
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

    public var isStarted: Bool {
        querySummary()?.isStarted ?? false
    }

    public var isShutdown: Bool {
        querySummary()?.isShutdown ?? false
    }

    public func start() async throws {
        swiftState.withLock { $0.isShutdown = false }
        lifecycleLock.withLock { _ in
            _ = crane_mock_host_start(handle)
            crane_mock_host_set_delegate(handle, Self.cEventCallback, retainedEventRelay.toOpaque())
        }
    }

    public func startDevTools(_ options: FyreDevToolsOptions) async throws -> FyreDevToolsInfo? {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDevToolsOptions(options)
        var outInfoWire = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { optBytes in
            crane_mock_host_start_devtools(handle, optBytes, &outInfoWire)
        }
        defer { crane_bytes_free(outInfoWire) }
        if status == CRANE_MOCK_ERR_SHUTDOWN {
            throw LocalVMLHostError.hostShutDown
        }
        guard status == CRANE_MOCK_OK else {
            throw mapCraneStatusError(status, context: "startDevTools")
        }
        var decoder = CraneWireDecoder(owned: outInfoWire)
        guard let decoded = try? decoder.readDevToolsInfo(), decoded.active else {
            return nil
        }
        return decoded.info
    }

    public func stopDevTools() async {
        crane_mock_host_stop_devtools(handle)
    }

    public func shutdown() async {
        let evicted: (
            [FyreTabID: GeometrySnapshot],
            [InputHandler],
            [DialogResponseHandler],
            [CallResponseHandler],
            [ClientProfileHandler],
            [String: any FyreCapabilityProvider]
        ) = swiftState.withLock { state in
            state.isShutdown = true
            let oldInputs = state.inputHandlers
            state.inputHandlers = []
            let oldDialogs = state.dialogResponseHandlers
            state.dialogResponseHandlers = []
            let oldCalls = state.callResponseHandlers
            state.callResponseHandlers = []
            let oldProfiles = state.clientProfileHandlers
            state.clientProfileHandlers = []
            let oldCaps = state.capabilities
            state.capabilities = [:]
            state.dialogResponses.removeAll()
            return (eventRelay.closeAllTabs(), oldInputs, oldDialogs, oldCalls, oldProfiles, oldCaps)
        }
        lifecycleLock.withLock { _ in
            crane_mock_host_set_delegate(handle, nil, nil)
            crane_mock_host_shutdown(handle)
        }
        withExtendedLifetime(evicted) {}
    }

    public func setSites(_ sites: [String]) async {
        swiftState.withLock { $0.servers = sites.compactMap { URL(string: $0)?.host() } }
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
        let status = withCraneBytes(encoder.bytes) { profileBytes in
            crane_mock_host_create_tab(handle, crane_bytes_t(ptr: nil, len: 0), profileBytes, isScriptClosable, &tabID)
        }
        if status == CRANE_MOCK_ERR_SHUTDOWN {
            throw LocalVMLHostError.hostShutDown
        }
        guard status == CRANE_MOCK_OK else {
            throw LocalVMLHostError.hostShutDown
        }

        _ = eventRelay.setGeometry(geometry, of: tabID)
        CraneGeometry.follow(geometry, of: tabID, in: handle)

        if let initialURL {
            await navigate(tabID: tabID, url: initialURL)
        }
        return tabID
    }

    public func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {
        // A page can ask the user first, and then the tab is still there. The engine says when it has closed.
        let geometry = promptUnload ? nil : eventRelay.setGeometry(nil, of: tabID)
        crane_mock_host_close_tab(handle, tabID, promptUnload)
        withExtendedLifetime(geometry) {}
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
        let shouldRecord = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            state.dialogResponses[requestID] = response
            return true
        }
        guard shouldRecord else { return }
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDialogResponse(response)
        withCraneBytes(encoder.bytes) { respBytes in
            crane_mock_host_respond_dialog(handle, requestID, respBytes)
        }
    }

    public func respondToCall(id: UInt64, response: FyreCallResponse) async {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeCallResponse(response)
        withCraneBytes(encoder.bytes) { crane_mock_host_respond_call(handle, id, $0) }
    }

    public func respondToFile(id: UInt64, destination: URL?) async {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeOptString(destination?.path(percentEncoded: false))
        withCraneBytes(encoder.bytes) { crane_mock_host_respond_file(handle, id, $0) }
    }

    public func retryFile(id: UInt64) async {
        crane_mock_host_retry_file(handle, id)
    }

    public func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeResourceRequest(request)
        let status = withCraneBytes(encoder.bytes) { crane_mock_host_load_resource(handle, tabID, $0) }
        // The tab can have closed in the meantime.
        guard status != CRANE_MOCK_OK else { return }
        delegate?.hostDidReceiveResource(FyreResourceEvent(id: request.id, tabID: tabID, part: .failure(.noAnswer)))
    }

    public func cancelResource(id: UInt64) { crane_mock_host_cancel_resource(handle, id) }

    public func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] {
        var encoder = CraneWireEncoder()
        encoder.writeStringList(urls.map(\.absoluteString))
        var answers = crane_owned_bytes_t()
        let status = withCraneBytes(baseURL.absoluteString) { baseURL in
            withCraneBytes(encoder.bytes) { crane_mock_host_check_resources(handle, tabID, nodeID, kind.rawValue, baseURL, $0, &answers) }
        }
        defer { crane_bytes_free(answers) }
        // The tab can have closed in the meantime.
        guard status == CRANE_MOCK_OK, answers.len == urls.count else { return urls.map { _ in false } }
        return UnsafeBufferPointer(start: answers.ptr, count: answers.len).map { $0 == 1 }
    }

    public func webFrame(tabID: FyreTabID, nodeID: FyreNodeID, url: String) async -> FyreWebFrame? {
        var answer = crane_owned_bytes_t()
        let status = withCraneBytes(url) { crane_mock_host_web_frame(handle, tabID, nodeID, $0, &answer) }
        defer { crane_bytes_free(answer) }
        guard status == CRANE_MOCK_OK, answer.len > 0 else { return nil }
        var decoder = CraneWireDecoder(owned: answer)
        return try? decoder.readWebFrame()
    }

    public func notifyLayoutUpdated(tabID: FyreTabID) async {
        crane_mock_host_notify_layout_updated(handle, tabID)
    }

    public func setVisibility(tabID: FyreTabID, visible: Bool) async {
        crane_mock_host_set_visibility(handle, tabID, visible)
    }

    public func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async {
        let cVP = crane_viewport_metrics_t(
            width: metrics.width,
            height: metrics.height,
            scale_factor: metrics.scaleFactor,
            refresh_rate_hz: metrics.refreshRateHz
        )
        crane_mock_host_set_viewport(handle, tabID, cVP)
    }

    public func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeCSSEnv(env)
        withCraneBytes(encoder.bytes) { envBytes in
            crane_mock_host_set_css_env(handle, tabID, envBytes)
        }
    }

    public func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {
        let shouldUpdate = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            if tabID == 0 { state.clientProfile = profile }
            return true
        }
        guard shouldUpdate else { return }
        pushClientProfileToCrane(profile, tabID: tabID)
    }

    public func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async {
        var encoder = CraneWireEncoder(capacity: 512)
        encoder.writeDialectCapabilities(capabilities)
        if let probe = capabilities.supportsModifierSignature {
            let rawCtx = Unmanaged.passRetained(ProbeBox(probe)).toOpaque()
            withCraneBytes(encoder.bytes) { capsBytes in
                crane_mock_host_set_dialect_capabilities(
                    handle,
                    capsBytes,
                    Self.cProbeCallback,
                    rawCtx,
                    Self.cDestroyProbeBox
                )
            }
        } else {
            withCraneBytes(encoder.bytes) { capsBytes in
                crane_mock_host_set_dialect_capabilities(handle, capsBytes, nil, nil, nil)
            }
        }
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
        // Read capabilityID outside lock so re-entrant getters never deadlock.
        let capabilityID = provider.capabilityID
        let (stored, evicted): (Bool, (any FyreCapabilityProvider)?) = swiftState.withLock { state in
            guard !state.isShutdown else { return (false, nil) }
            return (true, state.capabilities.updateValue(provider, forKey: capabilityID))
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
            return (true, state.capabilities.removeValue(forKey: id))
        }
        if shouldUnregister {
            withCraneBytes(id) { idBytes in
                crane_mock_host_unregister_capability_id(handle, idBytes)
            }
        }
        withExtendedLifetime(evicted) {}
    }

    // MARK: - Inspection Helpers

    /// How often a client has said that something has moved.
    public var layoutUpdateCount: Int {
        Int(querySummary()?.layoutUpdateCount ?? 0)
    }

    public func geometrySnapshot(for tabID: FyreTabID) -> GeometrySnapshot? {
        eventRelay.geometry(of: tabID)
    }

    public func currentRoot(for tabID: FyreTabID) -> FyreSubtreeNode? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_TAB_TREE.rawValue), tabID, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK, outWire.len > 0 else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readSubtreeNode()
    }

    public func currentURL(for tabID: FyreTabID) -> URL? {
        guard let history = queryTabHistory(tabID: tabID) else { return nil }
        let idx = Int(history.currentIndex)
        guard idx >= 0 && idx < history.urls.count else { return nil }
        return URL(string: history.urls[idx])
    }

    public func canGoBack(tabID: FyreTabID) -> Bool {
        guard let history = queryTabHistory(tabID: tabID) else { return false }
        return history.currentIndex > 0
    }

    public func canGoForward(tabID: FyreTabID) -> Bool {
        guard let history = queryTabHistory(tabID: tabID) else { return false }
        return history.currentIndex >= 0 && Int(history.currentIndex) + 1 < history.urls.count
    }

    public func dialogResponse(for requestID: UInt64) -> FyreDialogResponse? {
        swiftState.withLock { $0.dialogResponses[requestID] }
    }

    /// The profile of the tabs that open from now on.
    public var currentClientProfile: FyreClientProfile {
        swiftState.withLock { $0.clientProfile }
    }

    public func lastRequestAcceptHeader(for tabID: FyreTabID) -> String? {
        var outBytes = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_LAST_ACCEPT_HEADER.rawValue), tabID, &outBytes)
        defer { crane_bytes_free(outBytes) }
        guard status == CRANE_MOCK_OK, outBytes.len > 0 else { return nil }
        return craneOwnedBytesToString(outBytes)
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

    // MARK: - Internal Queries

    private func querySummary() -> CraneHostSummary? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_SUMMARY.rawValue), 0, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readHostSummary()
    }

    /// The history of a tab, as a script sees it.
    func queryTabHistory(tabID: FyreTabID) -> CraneTabHistory? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_TAB_HISTORY.rawValue), tabID, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readTabHistory()
    }
}
