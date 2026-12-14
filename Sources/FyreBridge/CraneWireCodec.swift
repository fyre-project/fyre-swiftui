import CCraneMock
import Foundation
import Synchronization

/// Wire decoding errors for `FYRE_WIRE_V1` buffers returned by `CCraneMock`.
public enum CraneWireError: Error, Sendable, Equatable {
    case unexpectedEOF
    case invalidMagic
    case invalidTag
    case limitExceeded
    case invalidUTF8
    case trailingBytes
}

/// Wire-level client profile matching `crane-mock` `types.ClientProfile`.
struct CraneWireClientProfile: Sendable, Equatable {
    var dialect: String
    var mediaType: String
    var params: [(key: String, value: String)]

    static func == (lhs: CraneWireClientProfile, rhs: CraneWireClientProfile) -> Bool {
        guard lhs.dialect == rhs.dialect,
              lhs.mediaType == rhs.mediaType,
              lhs.params.count == rhs.params.count else {
            return false
        }
        for i in lhs.params.indices {
            if lhs.params[i].key != rhs.params[i].key || lhs.params[i].value != rhs.params[i].value {
                return false
            }
        }
        return true
    }
}

struct CraneHostSummary: Sendable, Equatable {
    let isStarted: Bool
    let isShutdown: Bool
    let isOffline: Bool
    let openTabsCount: UInt32
    let recordedInputsCount: UInt32
    let recordedNavsCount: UInt32
    let recordedDialogsCount: UInt32
    let recordedProfilesCount: UInt32
    let recordedReachabilityCount: UInt32
    let recordedPrefsCount: UInt32
    let recordedMemoryCount: UInt32
    let capabilityIDsCount: UInt32
    let layoutUpdateCount: UInt64
    let flushStorageCount: UInt64
    let resyncRequestCount: UInt64
}

struct CraneTabHistory: Sendable, Equatable {
    let currentIndex: Int32
    let historyBaseIndex: Int32
    let urls: [String]
}

enum CraneRecordedNavAction: Sendable, Equatable {
    case navigate(String)
    case reload
    case goHistory(Int64)
}

struct CraneVSSParsedSummary: Sendable, Equatable {
    let topLevelItemCount: UInt32
    let totalRuleCount: UInt32
    let fontFaces: [FyreFontFacePayload]
    let diagnostics: [VSSDiagnostic]
}

struct CraneVSSInlineStyle: Sendable, Equatable {
    let customProperties: [VSSCustomPropertyDeclaration]
    let statements: [VSSRuleStatement]
    let diagnostics: [VSSDiagnostic]
}

struct CraneVSSResolveResult: Sendable, Equatable {
    let styleTable: [String]
    let nodeStyleIndices: [FyreNodeID: [Int]]
    let fontFaces: [FyreFontFacePayload]
    let diagnostics: [VSSDiagnostic]
}

// MARK: - C Bytes Helpers

@inline(__always)
func withCraneBytes<R>(_ string: String, _ body: (crane_bytes_t) throws -> R) rethrows -> R {
    var copy = string
    return try copy.withUTF8 { buffer in
        try body(crane_bytes_t(ptr: buffer.baseAddress, len: buffer.count))
    }
}

@inline(__always)
func withCraneBytes<R>(_ bytes: [UInt8], _ body: (crane_bytes_t) throws -> R) rethrows -> R {
    try bytes.withUnsafeBufferPointer { buffer in
        try body(crane_bytes_t(ptr: buffer.baseAddress, len: buffer.count))
    }
}

@inline(__always)
func withCraneBytes<R>(_ data: Data, _ body: (crane_bytes_t) throws -> R) rethrows -> R {
    try data.withUnsafeBytes { rawBuffer in
        let typed = rawBuffer.bindMemory(to: UInt8.self)
        return try body(crane_bytes_t(ptr: typed.baseAddress, len: typed.count))
    }
}

@inline(__always)
func craneBytesToData(_ bytes: crane_bytes_t) -> Data {
    guard let ptr = bytes.ptr, bytes.len > 0 else {
        return Data()
    }
    return Data(bytes: ptr, count: bytes.len)
}

@inline(__always)
func craneOwnedBytesToData(_ bytes: crane_owned_bytes_t) -> Data {
    guard let ptr = bytes.ptr, bytes.len > 0 else {
        return Data()
    }
    return Data(bytes: ptr, count: bytes.len)
}

@inline(__always)
func craneBytesToString(_ bytes: crane_bytes_t) -> String {
    guard let ptr = bytes.ptr, bytes.len > 0 else {
        return ""
    }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: bytes.len), as: UTF8.self)
}

@inline(__always)
func craneOwnedBytesToString(_ bytes: crane_owned_bytes_t) -> String {
    guard let ptr = bytes.ptr, bytes.len > 0 else {
        return ""
    }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: bytes.len), as: UTF8.self)
}

@inline(__always)
func craneOwnedBytesToArray(_ bytes: crane_owned_bytes_t) -> [UInt8] {
    guard let ptr = bytes.ptr, bytes.len > 0 else {
        return []
    }
    return Array(UnsafeBufferPointer(start: ptr, count: bytes.len))
}

@inline(__always)
func makeCraneOwnedBytes(from string: String) -> crane_owned_bytes_t {
    var copy = string
    return copy.withUTF8 { buffer in
        guard buffer.count > 0, let src = buffer.baseAddress else {
            return crane_owned_bytes_t(ptr: nil, len: 0)
        }
        let allocated = crane_alloc_bytes(buffer.count)
        guard let dst = allocated.ptr, allocated.len == buffer.count else {
            crane_bytes_free(allocated)
            return crane_owned_bytes_t(ptr: nil, len: 0)
        }
        dst.update(from: src, count: buffer.count)
        return allocated
    }
}

@inline(__always)
func makeCraneOwnedBytes(from data: Data) -> crane_owned_bytes_t {
    guard !data.isEmpty else {
        return crane_owned_bytes_t(ptr: nil, len: 0)
    }
    return data.withUnsafeBytes { rawBuffer in
        let typed = rawBuffer.bindMemory(to: UInt8.self)
        guard let src = typed.baseAddress, typed.count > 0 else {
            return crane_owned_bytes_t(ptr: nil, len: 0)
        }
        let allocated = crane_alloc_bytes(typed.count)
        guard let dst = allocated.ptr, allocated.len == typed.count else {
            crane_bytes_free(allocated)
            return crane_owned_bytes_t(ptr: nil, len: 0)
        }
        dst.update(from: src, count: typed.count)
        return allocated
    }
}

private final class CraneAsyncBridgeBox<T: Sendable>: @unchecked Sendable {
    private let state = Mutex<T?>(nil)

    func store(_ value: T) {
        state.withLock { $0 = value }
    }

    func load() -> T? {
        state.withLock { $0 }
    }
}

/// Bridges a synchronous C ABI callback invoked on a non-main worker thread to an `async` Swift closure
/// without blocking the MainActor or any Swift cooperative executor thread.
func runAsyncBridgeForC<T: Sendable>(
    fallback: @autoclosure () -> T,
    _ operation: @escaping @Sendable () async -> T
) -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = CraneAsyncBridgeBox<T>()
    Task.detached(priority: .userInitiated) {
        let value = await operation()
        box.store(value)
        semaphore.signal()
    }
    semaphore.wait()
    return box.load() ?? fallback()
}

/// Maps a non-OK `crane_mock_status` into a typed ``FyreHostBridgeError``.
func mapCraneStatusError(
    _ status: crane_mock_status,
    tabID: FyreTabID? = nil,
    context: String
) -> FyreHostBridgeError {
    switch status {
    case CRANE_MOCK_ERR_SHUTDOWN:
        return .hostShutDown
    case CRANE_MOCK_ERR_INVALID_ARGUMENT:
        return .invalidArgument(context)
    case CRANE_MOCK_ERR_NO_SUCH_TAB:
        return .noSuchTab(tabID ?? 0)
    case CRANE_MOCK_ERR_PARSE_FAILED:
        return .parseFailed(context)
    case CRANE_MOCK_ERR_OUT_OF_MEMORY:
        return .outOfMemory
    default:
        return .internalError("\(context) (status=\(status.rawValue))")
    }
}

// MARK: - FYRE_WIRE_V1 Encoder

struct CraneWireEncoder {
    static let wireMagic: UInt32 = 0x46595201 // "FYR\x01"
    var bytes: [UInt8] = []

    init(capacity: Int = 256) {
        bytes.reserveCapacity(capacity)
    }

    mutating func writeU8(_ value: UInt8) {
        bytes.append(value)
    }

    mutating func writeBool(_ value: Bool) {
        bytes.append(value ? 1 : 0)
    }

    mutating func writeU16(_ value: UInt16) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { bytes.append(contentsOf: $0) }
    }

    mutating func writeU32(_ value: UInt32) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { bytes.append(contentsOf: $0) }
    }

    mutating func writeI32(_ value: Int32) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { bytes.append(contentsOf: $0) }
    }

    mutating func writeU64(_ value: UInt64) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { bytes.append(contentsOf: $0) }
    }

    mutating func writeI64(_ value: Int64) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { bytes.append(contentsOf: $0) }
    }

    mutating func writeF64(_ value: Double) {
        writeU64(value.bitPattern)
    }

    mutating func writeRawBytes(_ data: Data) {
        writeU32(UInt32(data.count))
        bytes.append(contentsOf: data)
    }

    mutating func writeOptRawBytes(_ data: Data?) {
        if let data {
            writeU8(1)
            writeRawBytes(data)
        } else {
            writeU8(0)
        }
    }

    mutating func writeString(_ value: String) {
        var copy = value
        copy.withUTF8 { buffer in
            writeU32(UInt32(buffer.count))
            bytes.append(contentsOf: buffer)
        }
    }

    mutating func writeOptString(_ value: String?) {
        if let value {
            writeU8(1)
            writeString(value)
        } else {
            writeU8(0)
        }
    }

    mutating func writeOptU64(_ value: UInt64?) {
        if let value {
            writeU8(1)
            writeU64(value)
        } else {
            writeU8(0)
        }
    }

    mutating func writeOptI32(_ value: Int32?) {
        if let value {
            writeU8(1)
            writeI32(value)
        } else {
            writeU8(0)
        }
    }

    mutating func writeOptF64(_ value: Double?) {
        if let value {
            writeU8(1)
            writeF64(value)
        } else {
            writeU8(0)
        }
    }

    mutating func writeStringList(_ items: [String]) {
        writeU32(UInt32(items.count))
        for item in items {
            writeString(item)
        }
    }

    mutating func writeOptStringList(_ items: [String]?) {
        if let items {
            writeU8(1)
            writeStringList(items)
        } else {
            writeU8(0)
        }
    }

    mutating func writeKVList(_ items: [(key: String, value: String)]) {
        writeU32(UInt32(items.count))
        for item in items {
            writeString(item.key)
            writeString(item.value)
        }
    }

    mutating func writeAttributes(_ attributes: [String: String]) {
        writeU32(UInt32(attributes.count))
        for (key, value) in attributes {
            writeString(key)
            writeString(value)
        }
    }

    mutating func writeControlState(_ state: FyreControlState) {
        switch state {
        case .none:
            writeU8(0)
        case let .text(value, selectionStart, selectionEnd):
            writeU8(1)
            writeString(value)
            writeOptI32(selectionStart.map { Int32(clamping: $0) })
            writeOptI32(selectionEnd.map { Int32(clamping: $0) })
        case let .checked(flag):
            writeU8(2)
            writeBool(flag)
        case let .selection(values):
            writeU8(3)
            writeStringList(values)
        case let .numeric(value, min, max, step):
            writeU8(4)
            writeF64(value)
            writeOptF64(min)
            writeOptF64(max)
            writeOptF64(step)
        case let .date(iso8601):
            writeU8(5)
            writeString(iso8601)
        case let .multiDate(iso8601Values):
            writeU8(6)
            writeStringList(iso8601Values)
        case let .color(cssValue):
            writeU8(7)
            writeString(cssValue)
        }
    }

    /// Strictly iterative pre-order encoder matching `wire.zig:writeSubtreeNode`.
    mutating func writeSubtreeNode(_ root: FyreSubtreeNode) {
        var stack: [FyreSubtreeNode] = [root]
        while let node = stack.popLast() {
            writeU64(node.id)
            writeU8(node.kind.rawValue)
            writeString(node.tagName)
            writeString(node.textValue)
            writeAttributes(node.attributes)
            writeControlState(node.controlState)
            writeU32(node.interactionStates.rawValue)
            writeOptStringList(node.resolvedStyleStatements)
            let children = node.children
            writeU32(UInt32(children.count))
            for child in children.reversed() {
                stack.append(child)
            }
        }
    }

    mutating func writeScrollAnchor(_ anchor: FyreScrollAnchor) {
        switch anchor {
        case .top: writeU8(0)
        case .center: writeU8(1)
        case .bottom: writeU8(2)
        case .leading: writeU8(3)
        case .trailing: writeU8(4)
        case .nearest: writeU8(5)
        }
    }

    mutating func writeRenderOp(_ op: RenderOp) {
        switch op {
        case let .resetDocument(root):
            writeU8(0)
            writeSubtreeNode(root)
        case let .insertSubtree(parentID, previousSiblingID, node):
            writeU8(1)
            writeU64(parentID)
            writeOptU64(previousSiblingID)
            writeSubtreeNode(node)
        case let .removeNode(nodeID):
            writeU8(2)
            writeU64(nodeID)
        case let .setAttribute(nodeID, name, value):
            writeU8(3)
            writeU64(nodeID)
            writeString(name)
            writeString(value)
        case let .removeAttribute(nodeID, name):
            writeU8(4)
            writeU64(nodeID)
            writeString(name)
        case let .setText(nodeID, text):
            writeU8(5)
            writeU64(nodeID)
            writeString(text)
        case let .setControlState(nodeID, state, acknowledgedEditRevision):
            writeU8(6)
            writeU64(nodeID)
            writeControlState(state)
            writeU64(acknowledgedEditRevision)
        case let .setFocus(nodeID):
            writeU8(7)
            writeOptU64(nodeID)
        case let .setInteractionStates(nodeID, states):
            writeU8(8)
            writeU64(nodeID)
            writeU32(states.rawValue)
        case let .scrollTo(nodeID, x, y, animated):
            writeU8(9)
            writeU64(nodeID)
            writeF64(x)
            writeF64(y)
            writeBool(animated)
        case let .scrollIntoView(nodeID, anchor, animated):
            writeU8(10)
            writeU64(nodeID)
            writeScrollAnchor(anchor)
            writeBool(animated)
        case let .setResolvedStyles(nodeID, statements):
            writeU8(11)
            writeU64(nodeID)
            writeOptStringList(statements)
        case let .setInternedStyles(nodeID, indices):
            writeU8(12)
            writeU64(nodeID)
            writeU32(UInt32(indices.count))
            for idx in indices {
                writeU32(UInt32(clamping: idx))
            }
        }
    }

    mutating func writeRenderOps(_ ops: [RenderOp]) {
        writeU32(UInt32(ops.count))
        for op in ops {
            writeRenderOp(op)
        }
    }

    mutating func writeRenderCommit(_ commit: RenderCommit) {
        writeU32(Self.wireMagic)
        writeU64(commit.tabID)
        writeU64(commit.sequence)
        writeU64(commit.timestampNanoseconds)
        writeStringList(commit.styleTable)
        writeRenderOps(commit.ops)
    }

    mutating func writeNavigationEvent(_ event: FyreNavigationEvent) {
        writeU64(event.tabID)
        switch event.kind {
        case .committed: writeU8(0)
        case .sameDocumentPush: writeU8(1)
        case .sameDocumentReplace: writeU8(2)
        case .sameDocumentTraverse: writeU8(3)
        }
        writeString(event.url.absoluteString)
        writeOptString(event.title)
        writeI32(Int32(clamping: event.entryIndex))
        writeString(event.entryKey)
        writePresentationHint(event.presentationHint)
    }

    mutating func writePresentationHint(_ hint: FyrePresentationHint?) {
        switch hint {
        case nil: writeU8(0)
        case .push: writeU8(1)
        case .replace: writeU8(2)
        case .sheet: writeU8(3)
        case .fullScreenCover: writeU8(4)
        case .popToRoot: writeU8(5)
        }
    }

    mutating func writeNavigationFailure(tabID: FyreTabID, failure: FyreNavigationFailure) {
        writeU64(tabID)
        writeString(failure.url.absoluteString)
        writeString(failure.message)
        writeOptI32(failure.statusCode.map { Int32(clamping: $0) })
        writeBool(failure.isOffline)
    }

    mutating func writeConnectionState(tabID: FyreTabID, state: FyreConnectionState) {
        switch state {
        case .launch:
            writeU8(0)
        case .connecting:
            writeU8(1)
        case .connected:
            writeU8(2)
        case let .disconnected(reason):
            writeU8(3)
            writeOptString(reason)
        case let .error(failure):
            writeU8(4)
            writeNavigationFailure(tabID: tabID, failure: failure)
        }
    }

    mutating func writeDialogRequest(_ req: FyreDialogRequest) {
        writeU64(req.id)
        writeU64(req.tabID)
        switch req.kind {
        case let .alert(message):
            writeU8(0)
            writeString(message)
            writeString("")
        case let .confirm(message):
            writeU8(1)
            writeString(message)
            writeString("")
        case let .prompt(message, defaultText):
            writeU8(2)
            writeString(message)
            writeString(defaultText)
        }
    }

    mutating func writeDialogResponse(_ response: FyreDialogResponse) {
        switch response {
        case let .accepted(text):
            writeBool(true)
            writeOptString(text)
        case .dismissed:
            writeBool(false)
            writeOptString(nil)
        }
    }

    mutating func writeFontFacePayload(_ payload: FyreFontFacePayload) {
        writeU64(payload.nodeID)
        writeString(payload.descriptor.family)
        writeU16(UInt16(clamping: payload.descriptor.weight.rawValue))
        switch payload.descriptor.style {
        case .normal: writeU8(0)
        case .italic: writeU8(1)
        case .oblique: writeU8(2)
        }
        switch payload.descriptor.display {
        case .auto: writeU8(0)
        case .block: writeU8(1)
        case .swap: writeU8(2)
        case .fallback: writeU8(3)
        case .optional: writeU8(4)
        }
        writeOptString(payload.descriptor.sourceURL?.absoluteString)
        writeOptRawBytes(payload.data)
    }

    mutating func writeInputEvent(_ event: FyreInputEvent) {
        switch event {
        case let .activate(nodeID):
            writeU8(0)
            writeU64(nodeID)
        case let .editControl(nodeID, state, editRevision):
            writeU8(1)
            writeU64(nodeID)
            writeControlState(state)
            writeU64(editRevision)
        case let .key(nodeID, key, code, isDown, modifiers):
            writeU8(2)
            writeOptU64(nodeID)
            writeString(key)
            writeString(code)
            writeBool(isDown)
            writeU32(modifiers.rawValue)
        case let .ime(nodeID, phase, text):
            writeU8(3)
            writeU64(nodeID)
            switch phase {
            case .start: writeU8(0)
            case .update: writeU8(1)
            case .end: writeU8(2)
            case .cancel: writeU8(3)
            }
            writeString(text)
        case let .focus(nodeID):
            writeU8(4)
            writeOptU64(nodeID)
        case let .hover(nodeID, isHovering):
            writeU8(5)
            writeU64(nodeID)
            writeBool(isHovering)
        case let .customEvent(nodeID, name, detailJSON):
            writeU8(6)
            writeU64(nodeID)
            writeString(name)
            writeOptString(detailJSON)
        }
    }

    mutating func writeClientProfile(_ profile: FyreClientProfile) {
        writeString("swiftui")
        writeString(FyreMediaType.swiftUIVML)
        writeKVList(profile.orderedParameters)
    }

    mutating func writeWireClientProfile(_ profile: CraneWireClientProfile) {
        writeString(profile.dialect)
        writeString(profile.mediaType)
        writeKVList(profile.params)
    }

    mutating func writeDialectCapabilities(_ capabilities: FyreDialectCapabilities) {
        writeString(capabilities.dialect)
        writeStringList(Array(capabilities.supportedElements))
        writeStringList(Array(capabilities.supportedModifiers))
        writeBool(capabilities.supportsModifierSignature != nil)
    }

    mutating func writeCSSEnv(_ env: FyreCSSEnv) {
        writeF64(env.safeAreaTop)
        writeF64(env.safeAreaRight)
        writeF64(env.safeAreaBottom)
        writeF64(env.safeAreaLeft)
        writeF64(env.keyboardHeight)
    }

    mutating func writeColorScheme(_ scheme: FyreColorScheme) {
        switch scheme {
        case .light: writeU8(0)
        case .dark: writeU8(1)
        case .system: writeU8(2)
        }
    }

    mutating func writeUserPreferences(_ prefs: FyreUserPreferences) {
        writeColorScheme(prefs.colorScheme)
        writeBool(prefs.reducedMotion)
        writeBool(prefs.highContrast)
    }

    mutating func writeReachability(_ state: FyreReachabilityState) {
        writeBool(state.isConnected)
        writeBool(state.isExpensive)
        writeBool(state.isConstrained)
        writeString(state.interfaceKind)
    }

    mutating func writeElementDefinitionSpec(_ spec: FyreElementDefinitionSpec) {
        writeString(spec.tagName)
        writeStringList(spec.observedAttributes)
        writeBool(spec.formAssociated)
        writeU8(spec.controlStateSchema.rawValue)
        writeString(spec.defaultAriaRole)
        writeStringList(spec.templateSlots)
        writeBool(spec.contextSpecificModifiers)
        writeStringList(spec.jsProperties)
        writeStringList(spec.jsMethods)
        writeStringList(spec.dispatchedEvents)
    }

    mutating func writeDialectManifest(_ manifest: FyreDialectManifest) {
        writeU32(Self.wireMagic)
        writeString(manifest.dialect)
        writeString(manifest.contentType)
        writeString(manifest.vssMediaType)
        writeU32(UInt32(manifest.elements.count))
        for element in manifest.elements {
            writeElementDefinitionSpec(element)
        }
        writeStringList(manifest.modifiers)
        writeStringList(manifest.nativeFunctions)
        writeStringList(manifest.capabilityIDs)
    }

    mutating func writeDevToolsOptions(_ options: FyreDevToolsOptions) {
        writeBool(options.enabled)
        writeString(options.host)
        writeU16(options.port)
        writeBool(options.enableMCP)
        writeU16(options.mcpPort)
    }

    mutating func writeDevToolsInfo(_ info: FyreDevToolsInfo, active: Bool) {
        writeBool(active)
        writeString(info.inspectorURL?.absoluteString ?? "")
        writeString(info.frontendURL?.absoluteString ?? "")
        writeString(info.mcpURL?.absoluteString ?? "")
        writeU16(info.port)
    }

    mutating func writeVSSResolveRequest(
        root: FyreSubtreeNode,
        stylesheets: [VSSStylesheetSource],
        registry: [String: VSSStylesheetSource],
        inlineBlocks: [(mediaType: String?, body: String)] = [],
        profile: FyreClientProfile?,
        viewport: FyreViewportMetrics?,
        preferences: FyreUserPreferences = FyreUserPreferences(colorScheme: .light),
        capabilities: FyreDialectCapabilities
    ) {
        writeU32(Self.wireMagic)
        writeSubtreeNode(root)

        writeU32(UInt32(stylesheets.count))
        for sheet in stylesheets {
            writeString(sheet.url?.absoluteString ?? "")
            writeOptString(sheet.contentType)
            writeString(sheet.vss)
        }

        writeU32(UInt32(registry.count))
        for (key, sheet) in registry {
            writeString(key)
            writeString(sheet.url?.absoluteString ?? key)
            writeOptString(sheet.contentType)
            writeString(sheet.vss)
        }

        writeU32(UInt32(inlineBlocks.count))
        for block in inlineBlocks {
            writeOptString(block.mediaType)
            writeString(block.body)
        }

        let effectiveScale = viewport?.scaleFactor ?? profile?.displayScale ?? 1.0
        writeF64(viewport?.width ?? 0)
        writeF64(viewport?.height ?? 0)
        writeF64(effectiveScale)
        writeColorScheme(preferences.colorScheme)
        writeBool(preferences.reducedMotion)
        writeBool(preferences.highContrast)

        if let profile {
            writeU8(1)
            writeClientProfile(profile)
        } else {
            writeU8(0)
        }

        writeDialectCapabilities(capabilities)
    }
}

// MARK: - FYRE_WIRE_V1 Decoder

struct CraneDecodeBudget: Sendable, Equatable {
    static let defaultMaxFrameBytes = 64 * 1024 * 1024
    static let defaultMaxTreeNodes = 500_000
    static let defaultMaxCommitOps = 100_000

    var maxBytes: Int = defaultMaxFrameBytes
    var maxNodes: Int = defaultMaxTreeNodes
    var maxOps: Int = defaultMaxCommitOps
    var nodesUsed: Int = 0
    var opsUsed: Int = 0

    mutating func consumeNode() throws {
        guard nodesUsed < maxNodes else { throw CraneWireError.limitExceeded }
        nodesUsed += 1
    }

    var remainingNodes: Int {
        max(0, maxNodes - nodesUsed)
    }

    mutating func consumeOps(_ count: Int) throws {
        guard count >= 0, count <= maxOps, opsUsed <= maxOps - count else {
            throw CraneWireError.limitExceeded
        }
        opsUsed += count
    }
}

struct CraneWireDecoder {
    static let maxFrameBytes = CraneDecodeBudget.defaultMaxFrameBytes
    static let maxTreeNodes = CraneDecodeBudget.defaultMaxTreeNodes
    static let maxCommitOps = CraneDecodeBudget.defaultMaxCommitOps
    static let maxListItems = 500_000
    static let maxStringBytes = 32 * 1024 * 1024
    /// Minimum encoded bytes of a single SubtreeNode:
    /// u64(8) + u8(1) + str(4) + str(4) + kv(4) + cs(1) + u32(4) + opt_strlist(1) + u32(4) = 31.
    static let minSubtreeNodeWireBytes = 31
    static let fallbackURL = URL(string: "about:blank")!

    private let base: UnsafePointer<UInt8>?
    private let count: Int
    private(set) var pos: Int = 0
    var budget: CraneDecodeBudget

    init(pointer: UnsafePointer<UInt8>?, count: Int, budget: CraneDecodeBudget = CraneDecodeBudget()) {
        self.base = pointer
        self.count = count
        self.budget = budget
    }

    init(bytes: crane_bytes_t, budget: CraneDecodeBudget = CraneDecodeBudget()) {
        self.base = bytes.ptr
        self.count = bytes.len
        self.budget = budget
    }

    init(owned: crane_owned_bytes_t, budget: CraneDecodeBudget = CraneDecodeBudget()) {
        self.base = UnsafePointer(owned.ptr)
        self.count = owned.len
        self.budget = budget
    }

    var remaining: Int { count - pos }

    func checkFrameBudget() throws {
        guard count <= budget.maxBytes else { throw CraneWireError.limitExceeded }
    }

    func checkListPrealloc(count itemCount: Int, maxItems: Int, minItemWireBytes: Int) throws {
        guard itemCount >= 0, itemCount <= maxItems else {
            throw CraneWireError.limitExceeded
        }
        if minItemWireBytes > 0 {
            let (minBytes, overflow) = itemCount.multipliedReportingOverflow(by: minItemWireBytes)
            if overflow || minBytes > remaining {
                throw CraneWireError.unexpectedEOF
            }
        }
    }

    func ensureFullyConsumed() throws {
        guard pos == count else {
            throw CraneWireError.trailingBytes
        }
    }

    private mutating func readCount() throws -> Int {
        let raw = try readU32()
        guard let converted = Int(exactly: raw) else {
            throw CraneWireError.limitExceeded
        }
        return converted
    }

    mutating func readU8() throws -> UInt8 {
        guard remaining >= 1, let base else { throw CraneWireError.unexpectedEOF }
        let v = base[pos]
        pos += 1
        return v
    }

    mutating func readBool() throws -> Bool {
        try readU8() != 0
    }

    mutating func readU16() throws -> UInt16 {
        guard remaining >= 2, let base else { throw CraneWireError.unexpectedEOF }
        let b0 = UInt16(base[pos])
        let b1 = UInt16(base[pos + 1]) << 8
        pos += 2
        return b0 | b1
    }

    mutating func readU32() throws -> UInt32 {
        guard remaining >= 4, let base else { throw CraneWireError.unexpectedEOF }
        let b0 = UInt32(base[pos])
        let b1 = UInt32(base[pos + 1]) << 8
        let b2 = UInt32(base[pos + 2]) << 16
        let b3 = UInt32(base[pos + 3]) << 24
        pos += 4
        return b0 | b1 | b2 | b3
    }

    mutating func readI32() throws -> Int32 {
        Int32(bitPattern: try readU32())
    }

    mutating func readU64() throws -> UInt64 {
        guard remaining >= 8, let base else { throw CraneWireError.unexpectedEOF }
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(base[pos + i]) << (i * 8)
        }
        pos += 8
        return val
    }

    mutating func readI64() throws -> Int64 {
        Int64(bitPattern: try readU64())
    }

    mutating func readF64() throws -> Double {
        Double(bitPattern: try readU64())
    }

    mutating func readRawBytes() throws -> Data {
        let len = try readCount()
        guard len <= Self.maxStringBytes else { throw CraneWireError.limitExceeded }
        guard len <= remaining else { throw CraneWireError.unexpectedEOF }
        guard len > 0, let base else { return Data() }
        let data = Data(bytes: base.advanced(by: pos), count: len)
        pos += len
        return data
    }

    mutating func readOptRawBytes() throws -> Data? {
        guard try readU8() != 0 else { return nil }
        return try readRawBytes()
    }

    mutating func readString() throws -> String {
        let len = try readCount()
        guard len <= Self.maxStringBytes else { throw CraneWireError.limitExceeded }
        guard len <= remaining else { throw CraneWireError.unexpectedEOF }
        guard len > 0, let base else { return "" }
        let slice = UnsafeBufferPointer(start: base.advanced(by: pos), count: len)
        pos += len
        guard let decoded = String(validating: slice, as: UTF8.self) else {
            throw CraneWireError.invalidUTF8
        }
        return decoded
    }

    mutating func readOptString() throws -> String? {
        guard try readU8() != 0 else { return nil }
        return try readString()
    }

    mutating func readOptU64() throws -> UInt64? {
        guard try readU8() != 0 else { return nil }
        return try readU64()
    }

    mutating func readOptI32() throws -> Int32? {
        guard try readU8() != 0 else { return nil }
        return try readI32()
    }

    mutating func readOptF64() throws -> Double? {
        guard try readU8() != 0 else { return nil }
        return try readF64()
    }

    mutating func readStringList() throws -> [String] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 4)
        guard itemCount > 0 else { return [] }
        var result: [String] = []
        result.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            result.append(try readString())
        }
        return result
    }

    mutating func readOptStringList() throws -> [String]? {
        guard try readU8() != 0 else { return nil }
        return try readStringList()
    }

    mutating func readKVList() throws -> [(key: String, value: String)] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 8)
        guard itemCount > 0 else { return [] }
        var result: [(key: String, value: String)] = []
        result.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let k = try readString()
            let v = try readString()
            result.append((key: k, value: v))
        }
        return result
    }

    mutating func readAttributes() throws -> [String: String] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 8)
        guard itemCount > 0 else { return [:] }
        var dict: [String: String] = [:]
        dict.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let k = try readString()
            let v = try readString()
            dict[k] = v
        }
        return dict
    }

    mutating func readControlState() throws -> FyreControlState {
        let tag = try readU8()
        switch tag {
        case 0:
            return .none
        case 1:
            let value = try readString()
            let selStart = try readOptI32().map(Int.init)
            let selEnd = try readOptI32().map(Int.init)
            return .text(value: value, selectionStart: selStart, selectionEnd: selEnd)
        case 2:
            return .checked(try readBool())
        case 3:
            return .selection(values: try readStringList())
        case 4:
            let value = try readF64()
            let minVal = try readOptF64()
            let maxVal = try readOptF64()
            let stepVal = try readOptF64()
            return .numeric(value: value, min: minVal, max: maxVal, step: stepVal)
        case 5:
            return .date(iso8601: try readString())
        case 6:
            return .multiDate(iso8601Values: try readStringList())
        case 7:
            return .color(cssValue: try readString())
        default:
            throw CraneWireError.invalidTag
        }
    }

    /// Strictly iterative pre-order decoder matching `wire.zig:readSubtreeNode` — safe at 2,000+ depth,
    /// bounded by aggregate commit-wide `DecodeBudget` and remaining-byte pre-alloc verification.
    mutating func readSubtreeNode() throws -> FyreSubtreeNode {
        try checkFrameBudget()

        struct Frame {
            let id: FyreNodeID
            let kind: FyreNodeKind
            let tagName: String
            let textValue: String
            let attributes: [String: String]
            let controlState: FyreControlState
            let interactionStates: FyreInteractionStates
            let resolvedStyleStatements: [String]?
            let expectedChildren: Int
            var children: [FyreSubtreeNode]
        }

        var stack: [Frame] = []
        var pendingChildren = 0

        while true {
            if !stack.isEmpty && pendingChildren > 0 {
                pendingChildren -= 1
            }
            try budget.consumeNode()

            let id = try readU64()
            let kindRaw = try readU8()
            guard let kind = FyreNodeKind(rawValue: kindRaw) else {
                throw CraneWireError.invalidTag
            }
            let tagName = try readString()
            let textValue = try readString()
            let attributes = try readAttributes()
            let controlState = try readControlState()
            let interactionStates = FyreInteractionStates(rawValue: try readU32())
            let resolvedStyles = try readOptStringList()
            let childCount = try readCount()

            if childCount > 0 {
                let (nextPending, overflow) = pendingChildren.addingReportingOverflow(childCount)
                guard !overflow else { throw CraneWireError.limitExceeded }
                try checkListPrealloc(
                    count: nextPending,
                    maxItems: budget.remainingNodes,
                    minItemWireBytes: Self.minSubtreeNodeWireBytes
                )
                pendingChildren = nextPending

                var childrenBuf: [FyreSubtreeNode] = []
                childrenBuf.reserveCapacity(childCount)
                stack.append(Frame(
                    id: id,
                    kind: kind,
                    tagName: tagName,
                    textValue: textValue,
                    attributes: attributes,
                    controlState: controlState,
                    interactionStates: interactionStates,
                    resolvedStyleStatements: resolvedStyles,
                    expectedChildren: childCount,
                    children: childrenBuf
                ))
                continue
            }

            var completed = FyreSubtreeNode(
                id: id,
                kind: kind,
                tagName: tagName,
                textValue: textValue,
                attributes: attributes,
                controlState: controlState,
                interactionStates: interactionStates,
                resolvedStyleStatements: resolvedStyles,
                children: []
            )

            while !stack.isEmpty {
                let lastIdx = stack.count - 1
                stack[lastIdx].children.append(completed)
                if stack[lastIdx].children.count < stack[lastIdx].expectedChildren {
                    break
                }
                let finished = stack.removeLast()
                completed = FyreSubtreeNode(
                    id: finished.id,
                    kind: finished.kind,
                    tagName: finished.tagName,
                    textValue: finished.textValue,
                    attributes: finished.attributes,
                    controlState: finished.controlState,
                    interactionStates: finished.interactionStates,
                    resolvedStyleStatements: finished.resolvedStyleStatements,
                    children: finished.children
                )
            }

            if stack.isEmpty {
                return completed
            }
        }
    }

    mutating func readScrollAnchor() throws -> FyreScrollAnchor {
        switch try readU8() {
        case 0: return .top
        case 1: return .center
        case 2: return .bottom
        case 3: return .leading
        case 4: return .trailing
        case 5: return .nearest
        default: throw CraneWireError.invalidTag
        }
    }

    mutating func readRenderOp() throws -> RenderOp {
        let tag = try readU8()
        switch tag {
        case 0:
            return .resetDocument(root: try readSubtreeNode())
        case 1:
            let parentID = try readU64()
            let prevSibling = try readOptU64()
            let node = try readSubtreeNode()
            return .insertSubtree(parentID: parentID, previousSiblingID: prevSibling, node: node)
        case 2:
            return .removeNode(nodeID: try readU64())
        case 3:
            let nodeID = try readU64()
            let name = try readString()
            let value = try readString()
            return .setAttribute(nodeID: nodeID, name: name, value: value)
        case 4:
            let nodeID = try readU64()
            let name = try readString()
            return .removeAttribute(nodeID: nodeID, name: name)
        case 5:
            let nodeID = try readU64()
            let text = try readString()
            return .setText(nodeID: nodeID, text: text)
        case 6:
            let nodeID = try readU64()
            let state = try readControlState()
            let acknowledgedEditRevision = try readU64()
            return .setControlState(
                nodeID: nodeID,
                state: state,
                acknowledgedEditRevision: acknowledgedEditRevision
            )
        case 7:
            return .setFocus(nodeID: try readOptU64())
        case 8:
            let nodeID = try readU64()
            let states = FyreInteractionStates(rawValue: try readU32())
            return .setInteractionStates(nodeID: nodeID, states: states)
        case 9:
            let nodeID = try readU64()
            let x = try readF64()
            let y = try readF64()
            let animated = try readBool()
            return .scrollTo(nodeID: nodeID, x: x, y: y, animated: animated)
        case 10:
            let nodeID = try readU64()
            let anchor = try readScrollAnchor()
            let animated = try readBool()
            return .scrollIntoView(nodeID: nodeID, anchor: anchor, animated: animated)
        case 11:
            let nodeID = try readU64()
            let stmts = try readOptStringList()
            return .setResolvedStyles(nodeID: nodeID, statements: stmts)
        case 12:
            let nodeID = try readU64()
            let idxCount = try readCount()
            try checkListPrealloc(count: idxCount, maxItems: Self.maxListItems, minItemWireBytes: 4)
            var indices: [Int] = []
            indices.reserveCapacity(idxCount)
            for _ in 0..<idxCount {
                indices.append(try readCount())
            }
            return .setInternedStyles(nodeID: nodeID, indices: indices)
        default:
            throw CraneWireError.invalidTag
        }
    }

    mutating func readRenderCommit() throws -> RenderCommit {
        try checkFrameBudget()
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        let tabID = try readU64()
        let sequence = try readU64()
        let timestampNS = try readU64()
        let styleTable = try readStringList()
        let opCount = try readCount()
        try budget.consumeOps(opCount)
        try checkListPrealloc(count: opCount, maxItems: budget.maxOps, minItemWireBytes: 2)
        var ops: [RenderOp] = []
        ops.reserveCapacity(opCount)
        for _ in 0..<opCount {
            ops.append(try readRenderOp())
        }
        try ensureFullyConsumed()
        return RenderCommit(
            tabID: tabID,
            sequence: sequence,
            timestampNanoseconds: timestampNS,
            ops: ops,
            styleTable: styleTable
        )
    }

    mutating func readPresentationHint() throws -> FyrePresentationHint? {
        switch try readU8() {
        case 0: return nil
        case 1: return .push
        case 2: return .replace
        case 3: return .sheet
        case 4: return .fullScreenCover
        case 5: return .popToRoot
        default: throw CraneWireError.invalidTag
        }
    }

    mutating func readNavigationEvent() throws -> FyreNavigationEvent {
        let tabID = try readU64()
        let kind: FyreNavigationKind
        switch try readU8() {
        case 0: kind = .committed
        case 1: kind = .sameDocumentPush
        case 2: kind = .sameDocumentReplace
        case 3: kind = .sameDocumentTraverse
        default: throw CraneWireError.invalidTag
        }
        let urlStr = try readString()
        let url = URL(string: urlStr) ?? Self.fallbackURL
        let title = try readOptString()
        let entryIndex = Int(try readI32())
        let entryKey = try readString()
        let hint = try readPresentationHint()
        return FyreNavigationEvent(
            tabID: tabID,
            kind: kind,
            url: url,
            title: title,
            entryIndex: entryIndex,
            entryKey: entryKey,
            presentationHint: hint
        )
    }

    mutating func readNavigationFailure() throws -> (tabID: FyreTabID, failure: FyreNavigationFailure) {
        let tabID = try readU64()
        let urlStr = try readString()
        let url = URL(string: urlStr) ?? Self.fallbackURL
        let message = try readString()
        let statusCode = try readOptI32().map(Int.init)
        let isOffline = try readBool()
        return (
            tabID: tabID,
            failure: FyreNavigationFailure(
                url: url,
                message: message,
                statusCode: statusCode,
                isOffline: isOffline
            )
        )
    }

    mutating func readConnectionState() throws -> FyreConnectionState {
        switch try readU8() {
        case 0: return .launch
        case 1: return .connecting
        case 2: return .connected
        case 3: return .disconnected(reason: try readOptString())
        case 4:
            let (_, failure) = try readNavigationFailure()
            return .error(failure)
        default:
            throw CraneWireError.invalidTag
        }
    }

    mutating func readDialogRequest() throws -> FyreDialogRequest {
        let id = try readU64()
        let tabID = try readU64()
        let kindTag = try readU8()
        let message = try readString()
        let defaultText = try readString()
        let kind: FyreDialogKind
        switch kindTag {
        case 0: kind = .alert(message: message)
        case 1: kind = .confirm(message: message)
        case 2: kind = .prompt(message: message, defaultText: defaultText)
        default: throw CraneWireError.invalidTag
        }
        return FyreDialogRequest(id: id, tabID: tabID, kind: kind)
    }

    mutating func readDialogResponse() throws -> FyreDialogResponse {
        let accepted = try readBool()
        let text = try readOptString()
        return accepted ? .accepted(text: text) : .dismissed
    }

    mutating func readConsolePayload() throws -> (level: FyreConsoleLevel, message: String) {
        let level: FyreConsoleLevel
        switch try readU8() {
        case 0: level = .debug
        case 1: level = .log
        case 2: level = .info
        case 3: level = .warning
        case 4: level = .error
        default: throw CraneWireError.invalidTag
        }
        let message = try readString()
        return (level: level, message: message)
    }

    mutating func readFontFacePayload() throws -> FyreFontFacePayload {
        let nodeID = try readU64()
        let family = try readString()
        let rawWeight = Int(try readU16())
        let weight = FyreFontWeight(rawValue: rawWeight)
            ?? FyreFontWeight(cssValue: String(rawWeight))
            ?? .regular
        let style: FyreFontStyle
        switch try readU8() {
        case 0: style = .normal
        case 1: style = .italic
        case 2: style = .oblique
        default: throw CraneWireError.invalidTag
        }
        let display: FyreFontDisplay
        switch try readU8() {
        case 0: display = .auto
        case 1: display = .block
        case 2: display = .swap
        case 3: display = .fallback
        case 4: display = .optional
        default: throw CraneWireError.invalidTag
        }
        let sourceURL = try readOptString().flatMap(URL.init(string:))
        let data = try readOptRawBytes()
        let inferredExtension: String?
        if let rawExt = sourceURL?.pathExtension.lowercased(),
           rawExt == "ttf" || rawExt == "otf" || rawExt == "woff2" || rawExt == "ttc"
        {
            inferredExtension = rawExt
        } else {
            inferredExtension = nil
        }
        return FyreFontFacePayload(
            nodeID: nodeID,
            descriptor: FyreFontFaceDescriptor(
                family: family,
                sourceURL: sourceURL,
                weight: weight,
                style: style,
                display: display
            ),
            data: data,
            fileExtension: inferredExtension
        )
    }

    mutating func readVMLEnvelope() throws -> FyreVMLEnvelope {
        let root = try readSubtreeNode()
        let title = try readOptString()

        let linkCount = Int(try readU32())
        try checkListPrealloc(count: linkCount, maxItems: Self.maxListItems, minItemWireBytes: 6)
        var links: [FyreEnvelopeStylesheetLink] = []
        links.reserveCapacity(linkCount)
        for _ in 0..<linkCount {
            let href = try readString()
            let mediaType = try readOptString()
            let mediaQuery = try readOptString()
            links.append(FyreEnvelopeStylesheetLink(href: href, mediaType: mediaType, mediaQuery: mediaQuery))
        }

        let inlineStyleCount = Int(try readU32())
        try checkListPrealloc(count: inlineStyleCount, maxItems: Self.maxListItems, minItemWireBytes: 5)
        for _ in 0..<inlineStyleCount {
            _ = try readOptString()
            _ = try readString()
        }

        let fontCount = Int(try readU32())
        try checkListPrealloc(count: fontCount, maxItems: Self.maxListItems, minItemWireBytes: 18)
        var fontFaces: [FyreFontFacePayload] = []
        fontFaces.reserveCapacity(fontCount)
        for _ in 0..<fontCount {
            fontFaces.append(try readFontFacePayload())
        }

        let templateCount = Int(try readU32())
        try checkListPrealloc(count: templateCount, maxItems: Self.maxListItems, minItemWireBytes: 33)
        var lifecycleTemplates: [FyreEnvelopeLifecycleTemplate] = []
        lifecycleTemplates.reserveCapacity(templateCount)
        for _ in 0..<templateCount {
            let kindRaw = try readU8()
            let presRaw = try readU8()
            let node = try readSubtreeNode()
            lifecycleTemplates.append(
                FyreEnvelopeLifecycleTemplate(
                    kindRawValue: kindRaw,
                    presentationRawValue: presRaw,
                    node: node
                )
            )
        }

        return FyreVMLEnvelope(
            root: root,
            title: title,
            stylesheetLinks: links,
            fontFaces: fontFaces,
            lifecycleTemplates: lifecycleTemplates
        )
    }

    mutating func readCSSEnv() throws -> FyreCSSEnv {
        let top = try readF64()
        let right = try readF64()
        let bottom = try readF64()
        let left = try readF64()
        let keyboard = try readF64()
        return FyreCSSEnv(
            safeAreaTop: top,
            safeAreaRight: right,
            safeAreaBottom: bottom,
            safeAreaLeft: left,
            keyboardHeight: keyboard
        )
    }

    mutating func readInputEvent() throws -> FyreInputEvent {
        let tag = try readU8()
        switch tag {
        case 0:
            return .activate(nodeID: try readU64())
        case 1:
            let nodeID = try readU64()
            let state = try readControlState()
            let editRevision = try readU64()
            return .editControl(nodeID: nodeID, state: state, editRevision: editRevision)
        case 2:
            let nodeID = try readOptU64()
            let key = try readString()
            let code = try readString()
            let isDown = try readBool()
            let modifiers = FyreKeyModifiers(rawValue: try readU32())
            return .key(nodeID: nodeID, key: key, code: code, isDown: isDown, modifiers: modifiers)
        case 3:
            let nodeID = try readU64()
            let phase: FyreIMEPhase
            switch try readU8() {
            case 0: phase = .start
            case 1: phase = .update
            case 2: phase = .end
            case 3: phase = .cancel
            default: throw CraneWireError.invalidTag
            }
            let text = try readString()
            return .ime(nodeID: nodeID, phase: phase, text: text)
        case 4:
            return .focus(nodeID: try readOptU64())
        case 5:
            let nodeID = try readU64()
            let isHovering = try readBool()
            return .hover(nodeID: nodeID, isHovering: isHovering)
        case 6:
            let nodeID = try readU64()
            let name = try readString()
            let detail = try readOptString()
            return .customEvent(nodeID: nodeID, name: name, detailJSON: detail)
        default:
            throw CraneWireError.invalidTag
        }
    }

    mutating func readWireClientProfile() throws -> CraneWireClientProfile {
        let dialect = try readString()
        let mediaType = try readString()
        let params = try readKVList()
        return CraneWireClientProfile(dialect: dialect, mediaType: mediaType, params: params)
    }

    mutating func readColorScheme() throws -> FyreColorScheme {
        switch try readU8() {
        case 0: return .light
        case 1: return .dark
        case 2: return .system
        default: throw CraneWireError.invalidTag
        }
    }

    mutating func readUserPreferences() throws -> FyreUserPreferences {
        let scheme = try readColorScheme()
        let reducedMotion = try readBool()
        let highContrast = try readBool()
        return FyreUserPreferences(
            colorScheme: scheme,
            reducedMotion: reducedMotion,
            highContrast: highContrast
        )
    }

    mutating func readReachability() throws -> FyreReachabilityState {
        let isConnected = try readBool()
        let isExpensive = try readBool()
        let isConstrained = try readBool()
        let iface = try readString()
        return FyreReachabilityState(
            isConnected: isConnected,
            isExpensive: isExpensive,
            isConstrained: isConstrained,
            interfaceKind: iface
        )
    }

    mutating func readVSSDiagnostic() throws -> VSSDiagnostic {
        let severity: VSSDiagnostic.Severity
        switch try readU8() {
        case 0, 1: severity = .warning
        default: throw CraneWireError.invalidTag
        }
        let message = try readString()
        return VSSDiagnostic(severity: severity, message: message)
    }

    mutating func readVSSParsedSummary() throws -> CraneVSSParsedSummary {
        try checkFrameBudget()
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        let topLevel = try readU32()
        let totalRules = try readU32()
        let ffCount = try readCount()
        try checkListPrealloc(count: ffCount, maxItems: Self.maxListItems, minItemWireBytes: 18)
        var fontFaces: [FyreFontFacePayload] = []
        fontFaces.reserveCapacity(ffCount)
        for _ in 0..<ffCount {
            fontFaces.append(try readFontFacePayload())
        }
        let diagCount = try readCount()
        try checkListPrealloc(count: diagCount, maxItems: Self.maxListItems, minItemWireBytes: 5)
        var diagnostics: [VSSDiagnostic] = []
        diagnostics.reserveCapacity(diagCount)
        for _ in 0..<diagCount {
            diagnostics.append(try readVSSDiagnostic())
        }
        return CraneVSSParsedSummary(
            topLevelItemCount: topLevel,
            totalRuleCount: totalRules,
            fontFaces: fontFaces,
            diagnostics: diagnostics
        )
    }

    mutating func readVSSInlineStyle() throws -> CraneVSSInlineStyle {
        try checkFrameBudget()
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        let propCount = try readCount()
        try checkListPrealloc(count: propCount, maxItems: Self.maxListItems, minItemWireBytes: 8)
        var customProps: [VSSCustomPropertyDeclaration] = []
        customProps.reserveCapacity(propCount)
        for _ in 0..<propCount {
            let name = try readString()
            let value = try readString()
            customProps.append(VSSCustomPropertyDeclaration(name: name, value: value))
        }
        let stmtCount = try readCount()
        try checkListPrealloc(count: stmtCount, maxItems: Self.maxListItems, minItemWireBytes: 1)
        var statements: [VSSRuleStatement] = []
        statements.reserveCapacity(stmtCount)
        for _ in 0..<stmtCount {
            switch try readU8() {
            case 0:
                statements.append(.reset)
            case 1:
                statements.append(.modifier(try readString()))
            default:
                throw CraneWireError.invalidTag
            }
        }
        let diagCount = try readCount()
        try checkListPrealloc(count: diagCount, maxItems: Self.maxListItems, minItemWireBytes: 5)
        var diagnostics: [VSSDiagnostic] = []
        diagnostics.reserveCapacity(diagCount)
        for _ in 0..<diagCount {
            diagnostics.append(try readVSSDiagnostic())
        }
        return CraneVSSInlineStyle(
            customProperties: customProps,
            statements: statements,
            diagnostics: diagnostics
        )
    }

    mutating func readVSSResolveResult() throws -> CraneVSSResolveResult {
        try checkFrameBudget()
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        let styleTable = try readStringList()
        let mapCount = try readCount()
        try checkListPrealloc(count: mapCount, maxItems: Self.maxListItems, minItemWireBytes: 12)
        var nodeStyleIndices: [FyreNodeID: [Int]] = [:]
        nodeStyleIndices.reserveCapacity(mapCount)
        for _ in 0..<mapCount {
            let nodeID = try readU64()
            let idxCount = try readCount()
            try checkListPrealloc(count: idxCount, maxItems: Self.maxListItems, minItemWireBytes: 4)
            var indices: [Int] = []
            indices.reserveCapacity(idxCount)
            for _ in 0..<idxCount {
                indices.append(try readCount())
            }
            nodeStyleIndices[nodeID] = indices
        }
        let ffCount = try readCount()
        try checkListPrealloc(count: ffCount, maxItems: Self.maxListItems, minItemWireBytes: 18)
        var fontFaces: [FyreFontFacePayload] = []
        fontFaces.reserveCapacity(ffCount)
        for _ in 0..<ffCount {
            fontFaces.append(try readFontFacePayload())
        }
        let diagCount = try readCount()
        try checkListPrealloc(count: diagCount, maxItems: Self.maxListItems, minItemWireBytes: 5)
        var diagnostics: [VSSDiagnostic] = []
        diagnostics.reserveCapacity(diagCount)
        for _ in 0..<diagCount {
            diagnostics.append(try readVSSDiagnostic())
        }
        return CraneVSSResolveResult(
            styleTable: styleTable,
            nodeStyleIndices: nodeStyleIndices,
            fontFaces: fontFaces,
            diagnostics: diagnostics
        )
    }

    mutating func readHostSummary() throws -> CraneHostSummary {
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        return CraneHostSummary(
            isStarted: try readBool(),
            isShutdown: try readBool(),
            isOffline: try readBool(),
            openTabsCount: try readU32(),
            recordedInputsCount: try readU32(),
            recordedNavsCount: try readU32(),
            recordedDialogsCount: try readU32(),
            recordedProfilesCount: try readU32(),
            recordedReachabilityCount: try readU32(),
            recordedPrefsCount: try readU32(),
            recordedMemoryCount: try readU32(),
            capabilityIDsCount: try readU32(),
            layoutUpdateCount: try readU64(),
            flushStorageCount: try readU64(),
            resyncRequestCount: try readU64()
        )
    }

    mutating func readOpenTabs() throws -> [FyreTabID] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 8)
        var tabs: [FyreTabID] = []
        tabs.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            tabs.append(try readU64())
        }
        return tabs
    }

    mutating func readTabHistory() throws -> CraneTabHistory {
        let currentIndex = try readI32()
        let baseIndex = try readI32()
        let urls = try readStringList()
        return CraneTabHistory(currentIndex: currentIndex, historyBaseIndex: baseIndex, urls: urls)
    }

    mutating func readRecordedInputs() throws -> [(tabID: FyreTabID, event: FyreInputEvent)] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 10)
        var items: [(tabID: FyreTabID, event: FyreInputEvent)] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let tabID = try readU64()
            let event = try readInputEvent()
            items.append((tabID: tabID, event: event))
        }
        return items
    }

    mutating func readRecordedNavs() throws -> [(tabID: FyreTabID, action: CraneRecordedNavAction)] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 9)
        var items: [(tabID: FyreTabID, action: CraneRecordedNavAction)] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let tabID = try readU64()
            let action: CraneRecordedNavAction
            switch try readU8() {
            case 0: action = .navigate(try readString())
            case 1: action = .reload
            case 2: action = .goHistory(try readI64())
            default: throw CraneWireError.invalidTag
            }
            items.append((tabID: tabID, action: action))
        }
        return items
    }

    mutating func readRecordedDialogs() throws -> [(requestID: UInt64, response: FyreDialogResponse)] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 10)
        var items: [(requestID: UInt64, response: FyreDialogResponse)] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let reqID = try readU64()
            let resp = try readDialogResponse()
            items.append((requestID: reqID, response: resp))
        }
        return items
    }

    mutating func readRecordedProfiles() throws -> [CraneWireClientProfile] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 12)
        var items: [CraneWireClientProfile] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            items.append(try readWireClientProfile())
        }
        return items
    }

    mutating func readRecordedReachability() throws -> [FyreReachabilityState] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 7)
        var items: [FyreReachabilityState] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            items.append(try readReachability())
        }
        return items
    }

    mutating func readRecordedPrefs() throws -> [FyreUserPreferences] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 3)
        var items: [FyreUserPreferences] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            items.append(try readUserPreferences())
        }
        return items
    }

    mutating func readRecordedMemory() throws -> [FyreMemoryPressureLevel] {
        let itemCount = try readCount()
        try checkListPrealloc(count: itemCount, maxItems: Self.maxListItems, minItemWireBytes: 1)
        var items: [FyreMemoryPressureLevel] = []
        items.reserveCapacity(itemCount)
        for _ in 0..<itemCount {
            let lvl = try readU8()
            items.append(lvl == 1 ? .critical : .warning)
        }
        return items
    }

    mutating func readElementDefinitionSpec() throws -> FyreElementDefinitionSpec {
        let tagName = try readString()
        let observedAttributes = try readStringList()
        let formAssociated = try readBool()
        let schemaRaw = try readU8()
        guard let schema = FyreControlStateSchema(rawValue: schemaRaw) else {
            throw CraneWireError.invalidTag
        }
        let defaultAriaRole = try readString()
        let templateSlots = try readStringList()
        let contextSpecificModifiers = try readBool()
        let jsProperties = try readStringList()
        let jsMethods = try readStringList()
        let dispatchedEvents = try readStringList()
        return FyreElementDefinitionSpec(
            tagName: tagName,
            observedAttributes: observedAttributes,
            formAssociated: formAssociated,
            controlStateSchema: schema,
            defaultAriaRole: defaultAriaRole,
            templateSlots: templateSlots,
            contextSpecificModifiers: contextSpecificModifiers,
            jsProperties: jsProperties,
            jsMethods: jsMethods,
            dispatchedEvents: dispatchedEvents
        )
    }

    mutating func readDialectManifest() throws -> FyreDialectManifest {
        try checkFrameBudget()
        let magic = try readU32()
        guard magic == CraneWireEncoder.wireMagic else { throw CraneWireError.invalidMagic }
        let dialect = try readString()
        let contentType = try readString()
        let vssMediaType = try readString()
        let elemCount = try readCount()
        try checkListPrealloc(count: elemCount, maxItems: Self.maxListItems, minItemWireBytes: 31)
        var elements: [FyreElementDefinitionSpec] = []
        elements.reserveCapacity(elemCount)
        for _ in 0..<elemCount {
            elements.append(try readElementDefinitionSpec())
        }
        let modifiers = try readStringList()
        let nativeFunctions = try readStringList()
        let capabilityIDs = try readStringList()
        try ensureFullyConsumed()
        return FyreDialectManifest(
            dialect: dialect,
            contentType: contentType,
            vssMediaType: vssMediaType,
            elements: elements,
            modifiers: modifiers,
            nativeFunctions: nativeFunctions,
            capabilityIDs: capabilityIDs
        )
    }

    mutating func readDevToolsOptions() throws -> FyreDevToolsOptions {
        let enabled = try readBool()
        let host = try readString()
        let port = try readU16()
        let enableMCP = try readBool()
        let mcpPort = try readU16()
        return FyreDevToolsOptions(
            enabled: enabled,
            host: host,
            port: port,
            enableMCP: enableMCP,
            mcpPort: mcpPort
        )
    }

    mutating func readDevToolsInfo() throws -> (active: Bool, info: FyreDevToolsInfo) {
        let active = try readBool()
        let inspectorStr = try readString()
        let frontendStr = try readString()
        let mcpStr = try readString()
        let port = try readU16()
        let info = FyreDevToolsInfo(
            inspectorURL: inspectorStr.isEmpty ? nil : URL(string: inspectorStr),
            frontendURL: frontendStr.isEmpty ? nil : URL(string: frontendStr),
            mcpURL: mcpStr.isEmpty ? nil : URL(string: mcpStr),
            port: port
        )
        return (active: active, info: info)
    }
}

// MARK: - Public FYRE_WIRE_V1 Codec Surface

/// Public `FYRE_WIRE_V1` deterministic binary codec helpers for `RenderCommit`, `InputEvent`,
/// `FontFacePayload`, `CSSEnv`, `DialectManifest`, and `DevToolsOptions` / `DevToolsInfo` payloads
/// exchanged with `CCraneMock`.
public enum FyreWireCodec {
    /// Linked `crane-mock` engine version string (e.g. `"0.3.0"`).
    public static var craneMockVersion: String {
        String(cString: crane_mock_version())
    }

    /// Encodes a ``RenderCommit`` into framed `FYRE_WIRE_V1` bytes (magic `0x46595201`).
    public static func encodeRenderCommit(_ commit: RenderCommit) -> Data {
        var encoder = CraneWireEncoder(capacity: 512)
        encoder.writeRenderCommit(commit)
        return Data(encoder.bytes)
    }

    /// Decodes framed `FYRE_WIRE_V1` bytes into a ``RenderCommit`` enforcing bounded budgets,
    /// strict UTF-8 validation, and exact buffer consumption.
    public static func decodeRenderCommit(_ data: Data) throws -> RenderCommit {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            return try decoder.readRenderCommit()
        }
    }

    /// Encodes a ``FyreInputEvent`` (`0..6` strictly) into `FYRE_WIRE_V1` bytes.
    public static func encodeInputEvent(_ event: FyreInputEvent) -> Data {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeInputEvent(event)
        return Data(encoder.bytes)
    }

    /// Decodes a standalone `FYRE_WIRE_V1` ``FyreInputEvent`` enforcing tags `0..6`,
    /// strict UTF-8 validation, and exact buffer consumption.
    public static func decodeInputEvent(_ data: Data) throws -> FyreInputEvent {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            try decoder.checkFrameBudget()
            let event = try decoder.readInputEvent()
            try decoder.ensureFullyConsumed()
            return event
        }
    }

    /// Encodes a ``FyreFontFacePayload`` into `FYRE_WIRE_V1` bytes (`CRANE_EVENT_FONT_FACE`).
    public static func encodeFontFacePayload(_ payload: FyreFontFacePayload) -> Data {
        var encoder = CraneWireEncoder(capacity: 128)
        encoder.writeFontFacePayload(payload)
        return Data(encoder.bytes)
    }

    /// Decodes a standalone `FYRE_WIRE_V1` ``FyreFontFacePayload`` (raw binary `font_bytes`,
    /// strict UTF-8 on `family`/`src_url`, exact buffer consumption).
    public static func decodeFontFacePayload(_ data: Data) throws -> FyreFontFacePayload {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            try decoder.checkFrameBudget()
            let payload = try decoder.readFontFacePayload()
            try decoder.ensureFullyConsumed()
            return payload
        }
    }

    /// Encodes physical TRBL ``FyreCSSEnv`` into 40 bytes of `FYRE_WIRE_V1`.
    public static func encodeCSSEnv(_ env: FyreCSSEnv) -> Data {
        var encoder = CraneWireEncoder(capacity: 40)
        encoder.writeCSSEnv(env)
        return Data(encoder.bytes)
    }

    /// Decodes standalone 40-byte `FYRE_WIRE_V1` physical TRBL ``FyreCSSEnv``.
    public static func decodeCSSEnv(_ data: Data) throws -> FyreCSSEnv {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            let env = try decoder.readCSSEnv()
            try decoder.ensureFullyConsumed()
            return env
        }
    }

    /// Encodes a ``FyreDialectManifest`` into framed `FYRE_WIRE_V1` bytes (magic `0x46595201`).
    public static func encodeDialectManifest(_ manifest: FyreDialectManifest) -> Data {
        var encoder = CraneWireEncoder(capacity: 1024)
        encoder.writeDialectManifest(manifest)
        return Data(encoder.bytes)
    }

    /// Decodes framed `FYRE_WIRE_V1` bytes into a ``FyreDialectManifest``.
    public static func decodeDialectManifest(_ data: Data) throws -> FyreDialectManifest {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            return try decoder.readDialectManifest()
        }
    }

    /// Encodes ``FyreDevToolsOptions`` into unframed `FYRE_WIRE_V1` bytes.
    public static func encodeDevToolsOptions(_ options: FyreDevToolsOptions) -> Data {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDevToolsOptions(options)
        return Data(encoder.bytes)
    }

    /// Decodes unframed `FYRE_WIRE_V1` `DevToolsInfo` bytes into an `(active, info)` tuple.
    public static func decodeDevToolsInfo(_ data: Data) throws -> (active: Bool, info: FyreDevToolsInfo) {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            let result = try decoder.readDevToolsInfo()
            try decoder.ensureFullyConsumed()
            return result
        }
    }

    /// Formats a ``FyreDialectManifest`` as human-readable JSON via `crane_wire_to_json`
    /// (`CRANE_WIRE_KIND_DIALECT_MANIFEST = 6`).
    public static func dialectManifestToJSON(_ manifest: FyreDialectManifest) throws -> String {
        let encoded = encodeDialectManifest(manifest)
        var outJSON = crane_owned_bytes_t()
        let status = withCraneBytes(encoded) { wireBytes in
            crane_wire_to_json(UInt32(CRANE_WIRE_KIND_DIALECT_MANIFEST.rawValue), wireBytes, &outJSON)
        }
        defer { crane_bytes_free(outJSON) }
        guard status == CRANE_MOCK_OK else {
            throw mapCraneStatusError(status, context: "crane_wire_to_json(CRANE_WIRE_KIND_DIALECT_MANIFEST)")
        }
        return craneOwnedBytesToString(outJSON)
    }
}
