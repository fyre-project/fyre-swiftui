import CCraneMock
import Foundation
import Synchronization

/// Error raised by ``LocalVMLParser`` when a VML document cannot be parsed as valid XML.
public enum LocalVMLParseError: Error, Sendable, Equatable, CustomStringConvertible {
    case emptyInput
    case invalidUTF8
    case xmlParseError(message: String, line: Int, column: Int)
    case missingRootElement

    public var description: String {
        switch self {
        case .emptyInput:
            return "VML input is empty."
        case .invalidUTF8:
            return "VML input could not be encoded as UTF-8."
        case let .xmlParseError(message, line, column):
            return "VML XML parse error at line \(line), column \(column): \(message)"
        case .missingRootElement:
            return "VML document did not contain a root element."
        }
    }
}

/// Errors raised by ``LocalVMLMockHost`` lifecycle operations.
public enum LocalVMLHostError: Error, Sendable, Equatable, CustomStringConvertible {
    case hostShutDown

    public var description: String {
        switch self {
        case .hostShutDown:
            return "LocalVMLMockHost has been shut down; call start() before creating new tabs."
        }
    }
}

/// Strict case-sensitive XML parser delegating VML 2.0 parsing to `crane_vml_parse` in `CCraneMock`.
public enum LocalVMLParser {
    /// Parses a VML XML string into a `.document` root ``FyreSubtreeNode``.
    ///
    /// Preserves exact casing for all tag names and attribute keys, and infers initial
    /// ``FyreControlState`` for built-in SwiftUI/VML form controls.
    public static func parse(_ vml: String, startingNodeID: inout FyreNodeID) throws -> FyreSubtreeNode {
        var cursor = startingNodeID
        var outWire = crane_owned_bytes_t()
        var outErr = crane_owned_bytes_t()
        var errLine: UInt32 = 0
        var errCol: UInt32 = 0
        let status = withCraneBytes(vml) { vmlBytes in
            crane_vml_parse_ex(vmlBytes, &cursor, false, &outWire, &outErr, &errLine, &errCol)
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
            throw LocalVMLParseError.xmlParseError(
                message: errMsg.isEmpty ? "Malformed XML document" : errMsg,
                line: Int(errLine),
                column: Int(errCol)
            )
        }

        var decoder = CraneWireDecoder(owned: outWire)
        guard let root = try? decoder.readSubtreeNode() else {
            throw LocalVMLParseError.xmlParseError(
                message: "Failed to decode VML subtree wire buffer",
                line: 0,
                column: 0
            )
        }
        startingNodeID = cursor
        return root
    }

    /// Parses a VML 2.1 document using `crane_vml_parse_ex(..., extract_envelope: true, ...)`
    /// returning the extracted body root, `<title>`, `<link rel="stylesheet">` references,
    /// `<FontFace>` descriptors, and `<head>` lifecycle templates (`client-spec v1.2.0 §5.2`).
    public static func parseEnvelope(
        _ vml: String,
        startingNodeID: inout FyreNodeID
    ) throws -> FyreVMLEnvelope {
        var cursor = startingNodeID
        var outWire = crane_owned_bytes_t()
        var outErr = crane_owned_bytes_t()
        var errLine: UInt32 = 0
        var errCol: UInt32 = 0
        let status = withCraneBytes(vml) { vmlBytes in
            crane_vml_parse_ex(vmlBytes, &cursor, true, &outWire, &outErr, &errLine, &errCol)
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
            throw LocalVMLParseError.xmlParseError(
                message: errMsg.isEmpty ? "Malformed XML document" : errMsg,
                line: Int(errLine),
                column: Int(errCol)
            )
        }

        var decoder = CraneWireDecoder(owned: outWire)
        guard let envelope = try? decoder.readVMLEnvelope() else {
            throw LocalVMLParseError.xmlParseError(
                message: "Failed to decode VML envelope wire buffer",
                line: 0,
                column: 0
            )
        }
        startingNodeID = cursor
        return envelope
    }
}

/// Strictly iterative, deterministic XML/VML serializer delegating to `crane_vml_serialize` in `CCraneMock`.
public enum LocalVMLSerializer {
    /// Serializes `node` back into canonical, deterministic VML XML markup.
    public static func serialize(_ node: FyreSubtreeNode) -> String {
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

/// Tier 2 local VML mock host backed directly by the shared Zig `crane-mock` engine (`CCraneMock`).
///
/// Parses real VML XML strings, resolves VSS 1.0 stylesheets, tracks live mutable document trees,
/// session history, and PWA offline caches in `crane-mock`, and bridges delegate callbacks,
/// dynamic/negotiated routes, hooks, and native capability providers over the C ABI.
public final class LocalVMLMockHost: FyreEngineHost, @unchecked Sendable {
    public typealias DynamicRouteHandler = @Sendable (URL) -> String
    public typealias NegotiatedRouteHandler = @Sendable (URL, String, FyreAcceptHeader) -> String
    public typealias InputHandler = @Sendable (LocalVMLMockHost, FyreTabID, FyreInputEvent) -> Void
    public typealias DialogResponseHandler = @Sendable (LocalVMLMockHost, UInt64, FyreDialogResponse) -> Void
    public typealias ClientProfileHandler = @Sendable (LocalVMLMockHost, FyreClientProfile) -> Void

    private static let fallbackURL = URL(string: "about:blank")!

    private struct SwiftState: Sendable {
        var customFontResourceFetcher: (any FyreFontResourceFetcher)?
        var geometries: [FyreTabID: GeometrySnapshot] = [:]
        var openTabSet: Set<FyreTabID> = []
        var capabilities: [String: any FyreCapabilityProvider] = [:]
        var inputHandlers: [InputHandler] = []
        var dialogResponseHandlers: [DialogResponseHandler] = []
        var clientProfileHandlers: [ClientProfileHandler] = []
        var dialogResponses: [UInt64: FyreDialogResponse] = [:]
        var clientProfile: FyreClientProfile = .currentSystemDefault()
        var isShutdown: Bool = false
    }

    /// Independently retained delegate relay box owned across the C handle lifetime so
    /// asynchronous/concurrent `on_event` callbacks can NEVER dereference a deallocating `LocalVMLMockHost`.
    private final class EventRelayBox: @unchecked Sendable {
        private struct RelayState: @unchecked Sendable {
            weak var delegate: (any FyreHostDelegate)?
            var isOffline: Bool = false
            var onlineRouteEnvelopes: [String: FyreVMLEnvelope] = [:]
            var offlineRouteEnvelopes: [String: FyreVMLEnvelope] = [:]
            var dynamicEnvelopesByURL: [String: FyreVMLEnvelope] = [:]
            var pendingLoadEnvelopeByTab: [FyreTabID: FyreVMLEnvelope] = [:]
        }

        private let storage = Mutex<RelayState>(RelayState())

        var delegate: (any FyreHostDelegate)? {
            get { storage.withLock { $0.delegate } }
            set { storage.withLock { $0.delegate = newValue } }
        }

        func setOffline(_ offline: Bool) {
            storage.withLock { $0.isOffline = offline }
        }

        func recordStaticRouteEnvelope(pathOrURL: String, offlineCached: Bool, envelope: FyreVMLEnvelope?) {
            storage.withLock { state in
                if offlineCached {
                    state.offlineRouteEnvelopes[pathOrURL] = envelope
                } else {
                    state.onlineRouteEnvelopes[pathOrURL] = envelope
                }
            }
        }

        func recordDynamicEnvelope(urlString: String, envelope: FyreVMLEnvelope?) {
            storage.withLock { state in
                if let envelope {
                    if state.dynamicEnvelopesByURL.count >= 256 {
                        state.dynamicEnvelopesByURL.removeAll(keepingCapacity: true)
                    }
                    state.dynamicEnvelopesByURL[urlString] = envelope
                } else {
                    state.dynamicEnvelopesByURL.removeValue(forKey: urlString)
                }
            }
        }

        func recordPendingLoadEnvelope(tabID: FyreTabID, envelope: FyreVMLEnvelope?) {
            storage.withLock { state in
                state.pendingLoadEnvelopeByTab[tabID] = envelope
            }
        }

        func resolveEnvelope(tabID: FyreTabID, url: URL) -> FyreVMLEnvelope? {
            let full = url.absoluteString
            let path = url.path.isEmpty ? "/" : url.path
            return storage.withLock { state in
                if let loadEnv = state.pendingLoadEnvelopeByTab.removeValue(forKey: tabID) {
                    return loadEnv
                }
                if let dynEnv = state.dynamicEnvelopesByURL[full] {
                    return dynEnv
                }
                if state.isOffline {
                    return state.offlineRouteEnvelopes[full] ?? state.offlineRouteEnvelopes[path]
                }
                return state.onlineRouteEnvelopes[full]
                    ?? state.onlineRouteEnvelopes[path]
                    ?? state.offlineRouteEnvelopes[full]
                    ?? state.offlineRouteEnvelopes[path]
            }
        }

        func clear() {
            storage.withLock { state in
                state.delegate = nil
                state.pendingLoadEnvelopeByTab.removeAll(keepingCapacity: false)
            }
        }
    }

    private final class WeakHostBox: @unchecked Sendable {
        weak var host: LocalVMLMockHost?
        init(_ host: LocalVMLMockHost) { self.host = host }
    }

    private final class DynamicRouteBox: @unchecked Sendable {
        let handler: NegotiatedRouteHandler
        weak var host: LocalVMLMockHost?

        init(handler: @escaping NegotiatedRouteHandler, host: LocalVMLMockHost) {
            self.handler = handler
            self.host = host
        }
    }

    private final class ProbeBox: @unchecked Sendable {
        let probe: @Sendable (String) -> Bool
        init(_ probe: @escaping @Sendable (String) -> Bool) { self.probe = probe }
    }

    private final class CapabilityHookBox: @unchecked Sendable {
        let hook: FyreCapabilityInvokeHook
        init(_ hook: @escaping FyreCapabilityInvokeHook) { self.hook = hook }
    }

    private final class NativeFunctionHookBox: @unchecked Sendable {
        let hook: FyreNativeFunctionInvokeHook
        init(_ hook: @escaping FyreNativeFunctionInvokeHook) { self.hook = hook }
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
                if let envelope = relay.resolveEnvelope(tabID: nav.tabID, url: nav.url) {
                    delegate.hostDidReceiveDocumentEnvelope(tabID: nav.tabID, url: nav.url, envelope: envelope)
                }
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

    private static let cDynamicRouteCallback: crane_dynamic_route_fn = { ctx, urlBytes, acceptBytes, profileWire in
        guard let ctx else { return crane_owned_bytes_t(ptr: nil, len: 0) }
        let box = Unmanaged<DynamicRouteBox>.fromOpaque(ctx).takeUnretainedValue()
        let urlStr = craneBytesToString(urlBytes)
        let url = URL(string: urlStr) ?? LocalVMLMockHost.fallbackURL
        let acceptHeader = craneBytesToString(acceptBytes)

        let fallbackProfile = box.host?.swiftState.withLock({ $0.clientProfile })
            ?? FyreClientProfile.currentSystemDefault()

        var params: [String: String] = [:]
        var mediaType = FyreMediaType.swiftUIVML
        var decoder = CraneWireDecoder(bytes: profileWire)
        if let wireProfile = try? decoder.readWireClientProfile() {
            mediaType = wireProfile.mediaType.isEmpty ? FyreMediaType.swiftUIVML : wireProfile.mediaType
            params.reserveCapacity(wireProfile.params.count)
            for (k, v) in wireProfile.params {
                params[k] = v
            }
        }
        let hydratedProfile = FyreAcceptHeader.hydrateProfile(from: params, fallback: fallbackProfile)
        let parsed = FyreAcceptHeader(
            rawHeader: acceptHeader,
            mediaType: mediaType,
            quality: 1.0,
            parameters: params,
            profile: hydratedProfile
        )
        let vml = box.handler(url, acceptHeader, parsed)
        if let host = box.host {
            let envelope = LocalVMLMockHost.extractHeadEnvelopeMetadata(from: vml)
            host.eventRelay.recordDynamicEnvelope(urlString: url.absoluteString, envelope: envelope)
        }
        return makeCraneOwnedBytes(from: vml)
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
        let handlers = host.swiftState.withLock { state -> [InputHandler] in
            guard !state.isShutdown, state.openTabSet.contains(tabID) else { return [] }
            return state.inputHandlers
        }
        for handler in handlers {
            let alive = host.swiftState.withLock { !$0.isShutdown && $0.openTabSet.contains(tabID) }
            guard alive else { break }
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

    private static let cProfileHookCallback: crane_profile_hook_fn = { ctx, profileWire in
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
            handler(host, profile)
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
        pushClientProfileToCrane(initialProfile)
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

    private func pushClientProfileToCrane(_ profile: FyreClientProfile) {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(profile)
        withCraneBytes(encoder.bytes) { bytes in
            crane_mock_host_set_client_profile(handle, bytes)
        }
    }

    /// Extracts lightweight `<head>` metadata (stylesheet links + lifecycle templates) via
    /// `crane_vml_parse_ex(..., extract_envelope: true)` without retaining the full body DOM.
    private static func extractHeadEnvelopeMetadata(from vml: String) -> FyreVMLEnvelope? {
        guard vml.contains("<head") || vml.contains("template=") || vml.contains("<link") else {
            return FyreVMLEnvelope(root: FyreSubtreeNode(id: 0, kind: .document))
        }
        var nextID: FyreNodeID = 1
        guard let full = try? LocalVMLParser.parseEnvelope(vml, startingNodeID: &nextID) else {
            return nil
        }
        return FyreVMLEnvelope(
            root: FyreSubtreeNode(id: 0, kind: .document),
            title: full.title,
            stylesheetLinks: full.stylesheetLinks,
            fontFaces: [],
            lifecycleTemplates: full.lifecycleTemplates
        )
    }

    // MARK: - Route, Input & Dialog Registration

    /// Registers static VML content for `path` (e.g. `"/home"` or a full URL string).
    public func registerRoute(_ path: String, vml: String) {
        eventRelay.recordStaticRouteEnvelope(
            pathOrURL: path,
            offlineCached: false,
            envelope: Self.extractHeadEnvelopeMetadata(from: vml)
        )
        _ = withCraneBytes(path) { pathBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_register_route(handle, pathBytes, vmlBytes, false)
            }
        }
    }

    /// Registers a dynamic VML route generator for `path`.
    public func registerDynamicRoute(_ path: String, handler: @escaping @Sendable (URL) -> String) {
        registerDynamicRoute(path) { url, _, _ in
            handler(url)
        }
    }

    /// Registers an RFC 9110 `Accept`-negotiated dynamic VML route generator for `path`.
    public func registerDynamicRoute(_ path: String, handler: @escaping NegotiatedRouteHandler) {
        let box = DynamicRouteBox(handler: handler, host: self)
        let rawCtx = Unmanaged.passRetained(box).toOpaque()
        _ = withCraneBytes(path) { pathBytes in
            crane_mock_host_register_dynamic_route(
                handle,
                pathBytes,
                Self.cDynamicRouteCallback,
                rawCtx,
                Self.cDestroyDynamicRouteBox,
                false
            )
        }
    }

    /// Registers static VML content for `pathOrURL` that succeeds even while ``isSimulatedOffline`` is `true`.
    public func registerOfflineCachedRoute(_ pathOrURL: String, vml: String) {
        eventRelay.recordStaticRouteEnvelope(
            pathOrURL: pathOrURL,
            offlineCached: true,
            envelope: Self.extractHeadEnvelopeMetadata(from: vml)
        )
        _ = withCraneBytes(pathOrURL) { pathBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_register_route(handle, pathBytes, vmlBytes, true)
            }
        }
    }

    /// Registers a dynamic VML route served even while ``isSimulatedOffline`` is `true`.
    public func registerDynamicOfflineCachedRoute(
        _ pathOrURL: String,
        handler: @escaping @Sendable (URL) -> String
    ) {
        registerDynamicOfflineCachedRoute(pathOrURL) { url, _, _ in
            handler(url)
        }
    }

    /// Registers an RFC 9110 `Accept`-negotiated dynamic VML route served even while ``isSimulatedOffline`` is `true`.
    public func registerDynamicOfflineCachedRoute(
        _ pathOrURL: String,
        handler: @escaping NegotiatedRouteHandler
    ) {
        let box = DynamicRouteBox(handler: handler, host: self)
        let rawCtx = Unmanaged.passRetained(box).toOpaque()
        _ = withCraneBytes(pathOrURL) { pathBytes in
            crane_mock_host_register_dynamic_route(
                handle,
                pathBytes,
                Self.cDynamicRouteCallback,
                rawCtx,
                Self.cDestroyDynamicRouteBox,
                true
            )
        }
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

    // MARK: - VSS 1.0 Stylesheet Registration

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
        eventRelay.setOffline(offline)
        crane_mock_host_set_simulated_offline(handle, offline)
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

    /// Registers a handler notified outside the host lock whenever ``setClientProfile(_:)`` updates
    /// the active client profile.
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
    public func emitOps(tabID: FyreTabID, ops: [RenderOp]) -> RenderCommit {
        // Guard before linear FYRE_WIRE_V1 encoding: Swift `FyreSubtreeNode` structs can share
        // child arrays to form exponential DAGs (e.g. 32-level binary DAG = 8.5B virtual nodes).
        // `MutableTree` atomically rejects any `.resetDocument`/`.insertSubtree` containing
        // duplicate intra-subtree node IDs without mutating the tree or advancing `nextNodeID`,
        // so filter those invalid ops out before serializing onto the wire.
        let wireOps = ops.filter { op in
            switch op {
            case let .resetDocument(root):
                return !Self.subtreeHasDuplicateNodeIDs(root)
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
            crane_mock_host_emit_ops(handle, tabID, opsBytes, false, 0, &outCommitWire)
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
        let hintTag: UInt8
        switch presentationHint {
        case nil: hintTag = 0
        case .push: hintTag = 1
        case .replace: hintTag = 2
        case .sheet: hintTag = 3
        case .fullScreenCover: hintTag = 4
        case .popToRoot: hintTag = 5
        }
        let urlStr = (url ?? Self.fallbackURL).absoluteString
        eventRelay.recordPendingLoadEnvelope(
            tabID: tabID,
            envelope: Self.extractHeadEnvelopeMetadata(from: vml)
        )
        var outCommitWire = crane_owned_bytes_t()
        let status = withCraneBytes(urlStr) { urlBytes in
            withCraneBytes(vml) { vmlBytes in
                crane_mock_host_load_vml_ex(handle, tabID, urlBytes, vmlBytes, hintTag, &outCommitWire)
            }
        }
        if status != CRANE_MOCK_OK {
            eventRelay.recordPendingLoadEnvelope(tabID: tabID, envelope: nil)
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

    public var delegate: (any FyreHostDelegate)? {
        get { eventRelay.delegate }
        set { eventRelay.delegate = newValue }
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
            [ClientProfileHandler],
            [String: any FyreCapabilityProvider]
        ) = swiftState.withLock { state in
            state.isShutdown = true
            let oldGeoms = state.geometries
            state.geometries = [:]
            state.openTabSet.removeAll()
            let oldInputs = state.inputHandlers
            state.inputHandlers = []
            let oldDialogs = state.dialogResponseHandlers
            state.dialogResponseHandlers = []
            let oldProfiles = state.clientProfileHandlers
            state.clientProfileHandlers = []
            let oldCaps = state.capabilities
            state.capabilities = [:]
            state.dialogResponses.removeAll()
            return (oldGeoms, oldInputs, oldDialogs, oldProfiles, oldCaps)
        }
        lifecycleLock.withLock { _ in
            crane_mock_host_set_delegate(handle, nil, nil)
            crane_mock_host_shutdown(handle)
        }
        withExtendedLifetime(evicted) {}
    }

    public func createTab(initialURL: URL?, geometry: GeometrySnapshot) async throws -> FyreTabID {
        var tabID: crane_tab_id = 0
        let status = crane_mock_host_create_tab(handle, crane_bytes_t(ptr: nil, len: 0), &tabID)
        if status == CRANE_MOCK_ERR_SHUTDOWN {
            throw LocalVMLHostError.hostShutDown
        }
        guard status == CRANE_MOCK_OK else {
            throw LocalVMLHostError.hostShutDown
        }

        let evictedGeometry: GeometrySnapshot? = swiftState.withLock { state in
            state.openTabSet.insert(tabID)
            return state.geometries.updateValue(geometry, forKey: tabID)
        }
        withExtendedLifetime(evictedGeometry) {}

        if let initialURL {
            await navigate(tabID: tabID, url: initialURL)
        }
        return tabID
    }

    public func closeTab(_ tabID: FyreTabID) async {
        let evictedGeometry: GeometrySnapshot? = swiftState.withLock { state in
            state.openTabSet.remove(tabID)
            return state.geometries.removeValue(forKey: tabID)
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

    public func goHistory(tabID: FyreTabID, delta: Int) async {
        crane_mock_host_go_history(handle, tabID, Int64(delta))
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

    public func setPreferences(_ preferences: FyreUserPreferences) async {
        var encoder = CraneWireEncoder(capacity: 16)
        encoder.writeUserPreferences(preferences)
        withCraneBytes(encoder.bytes) { prefsBytes in
            crane_mock_host_set_preferences(handle, prefsBytes)
        }
    }

    public func setClientProfile(_ profile: FyreClientProfile) async {
        let shouldUpdate = swiftState.withLock { state -> Bool in
            guard !state.isShutdown else { return false }
            state.clientProfile = profile
            return true
        }
        guard shouldUpdate else { return }
        pushClientProfileToCrane(profile)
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

    public func geometrySnapshot(for tabID: FyreTabID) -> GeometrySnapshot? {
        swiftState.withLock { $0.geometries[tabID] }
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

    private func queryTabHistory(tabID: FyreTabID) -> CraneTabHistory? {
        var outWire = crane_owned_bytes_t()
        let status = crane_mock_host_query(handle, UInt32(CRANE_QUERY_TAB_HISTORY.rawValue), tabID, &outWire)
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readTabHistory()
    }
}
