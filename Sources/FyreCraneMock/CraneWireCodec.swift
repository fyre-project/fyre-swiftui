import CCraneMock
import Foundation
import Synchronization
import FyreBridge

/// Wire decoding errors for buffers returned by `CCraneMock`.
enum CraneWireError: Error, Sendable, Equatable {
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
    case navigate(String, FyrePresentationHint?)
    case reload
    case goHistory(Int64)
    case returnToEntry(key: String, url: String, left: [String])
    case forgetEntry(key: String)
    case retry(isFromUser: Bool)
    case stop
    case close(promptUnload: Bool)
    case restoreTab(saved: Data, key: String)
}

extension FyrePresentationHint? {
    /// Its number in the wire format and in the C interface
    var number: UInt8 {
        switch self {
        case nil: 0
        case .push: 1
        case .replace: 2
        case .sheet: 3
        case .fullScreenCover: 4
        case .popToRoot: 5
        }
    }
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
func makeCraneOwnedBytes(from bytes: [UInt8]) -> crane_owned_bytes_t {
    bytes.withUnsafeBufferPointer { buffer in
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

/// The error of a refused call. `why` is what the engine says about it, for the author of the app, and can be empty.
func mapCraneStatusError(_ status: crane_mock_status, why: crane_owned_bytes_t, context: String) -> FyreHostBridgeError {
    let words = String(decoding: UnsafeBufferPointer(start: why.ptr, count: why.len), as: UTF8.self)
    return mapCraneStatusError(status, context: words.isEmpty ? context : "\(context): \(words)")
}

// MARK: - Wire Encoder

struct CraneWireEncoder {
    static let wireMagic: UInt32 = 0x46595202 // "FYR\x02"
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
        case let .files(ids):
            writeU8(8)
            writeStringList(ids)
        case let .json(text):
            writeU8(9)
            writeString(text)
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
            writeU8(node.preparedModifiers.rawValue)
            let children = node.children
            writeU32(UInt32(children.count))
            for child in children.reversed() {
                stack.append(child)
            }
        }
    }

    mutating func writeLifecycleTemplate(_ template: FyreDocument.LifecycleTemplate) {
        switch template.kind {
        case .launch: writeU8(0)
        case .connecting: writeU8(1)
        case .disconnected: writeU8(2)
        case .error: writeU8(3)
        }
        switch template.presentation {
        case .automatic: writeU8(0)
        case .overlay: writeU8(1)
        case .replace: writeU8(2)
        }
        writeSubtreeNode(template.root)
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
        case let .resetDocument(document):
            writeU8(0)
            writeString(document.url.absoluteString)
            writeOptString(document.title)
            writeBool(document.isFromCache)
            writeBool(document.clearsSavedTemplates)
            writeU32(UInt32(document.lifecycleTemplates.count))
            for template in document.lifecycleTemplates {
                writeLifecycleTemplate(template)
            }
            writeSubtreeNode(document.root)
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
        case let .setPreparedModifiers(nodeID, modifiers):
            writeU8(13)
            writeU64(nodeID)
            writeU8(modifiers.rawValue)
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
        writeOptString(commit.animation)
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
        writeU8(event.presentationHint.number)
        writeBool(event.isRestored)
        writeOptU64(event.sourceNodeID)
    }

    mutating func writeNavigationStart(_ start: FyreNavigationStart) {
        writeU64(start.tabID)
        writeString(start.url.absoluteString)
        writeOptString(start.entryKey)
        writeU8(start.presentationHint.number)
        writeOptU64(start.sourceNodeID)
    }

    mutating func writeNavigationAbort(tabID: FyreTabID, reason: FyreNavigationAbortReason) {
        writeU64(tabID)
        writeU8(reason.rawValue)
    }

    mutating func writeClickEnd(tabID: FyreTabID, nodeID: FyreNodeID) {
        writeU64(tabID)
        writeU64(nodeID)
    }

    mutating func writeRefreshEnd(tabID: FyreTabID, nodeID: FyreNodeID, hasWaited: Bool) {
        writeU64(tabID)
        writeU64(nodeID)
        writeBool(hasWaited)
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
            writeString(req.origin)
            writeString(message)
            writeString("")
        case let .confirm(message):
            writeU8(1)
            writeString(req.origin)
            writeString(message)
            writeString("")
        case let .prompt(message, defaultText):
            writeU8(2)
            writeString(req.origin)
            writeString(message)
            writeString(defaultText)
        case .leavePage, .sendAgain:
            writeU8(req.kind == .leavePage ? 3 : 4)
            writeString(req.origin)
            writeString("")
            writeString("")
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

    mutating func writeOpenURLRequest(_ request: FyreOpenURLRequest) {
        writeU64(request.tabID)
        writeString(request.url.absoluteString)
        writeU8(request.target.rawValue)
        writeBool(request.hasUserActivation)
        writeOptString(request.windowName)
        writeString(request.windowFeatures)
    }

    mutating func writeCall(_ call: FyreCall) {
        writeU64(call.id)
        writeU64(call.tabID)
        writeU64(call.nodeID)
        writeString(call.origin)
        writeString(call.url.absoluteString)
        writeBool(call.hasUserActivation)
        writeString(call.target)
        writeString(call.method)
        writeString(call.argumentJSON)
    }

    mutating func writeCancelledRequest(_ request: FyreCancelledRequest) {
        writeU64(request.tabID)
        writeU8(request.kind.rawValue)
        writeU64(request.id)
    }

    mutating func writeInvalidControls(_ invalid: FyreInvalidControls) {
        writeU64(invalid.tabID)
        writeU32(UInt32(invalid.controls.count))
        for control in invalid.controls {
            writeU64(control.nodeID)
            writeString(control.message)
        }
    }

    mutating func writeDismissal(_ dismissal: FyreDismissal) {
        writeU64(dismissal.tabID)
        writeU64(dismissal.nodeID)
        writeOptString(dismissal.returnValue)
    }

    mutating func writeBeforeUnload(tabID: FyreTabID, entryIndex: Int?) {
        writeU64(tabID)
        writeI32(entryIndex.map { Int32(clamping: $0) } ?? -1)
    }

    mutating func writeFileOffer(_ offer: FyreFileOffer) {
        writeU64(offer.id)
        writeU64(offer.tabID)
        writeString(offer.url.absoluteString)
        writeString(offer.name)
        writeString(offer.mimeType)
        writeOptU64(offer.size)
        writeBool(offer.isAttachment)
        writeBool(offer.hasUserActivation)
    }

    mutating func writeFileProgress(_ progress: FyreFileProgress) {
        writeU64(progress.id)
        writeU64(progress.tabID)
        writeU64(progress.received)
        writeU8(progress.state.rawValue)
    }

    mutating func writeResourceRequest(_ request: FyreResourceRequest) {
        writeU64(request.id)
        writeU64(request.nodeID)
        writeU8(request.kind.rawValue)
        writeString(request.url.absoluteString)
        writeString(request.accept)
        writeOptU64(request.maxBytes)
        writeOptString(request.knownVersion)
        writeBool(request.range != nil)
        if let range = request.range {
            writeU64(range.offset)
            writeOptU64(range.length)
        }
    }

    mutating func writeResourceEvent(_ event: FyreResourceEvent) {
        writeU64(event.id)
        writeU64(event.tabID)
        switch event.part {
        case .answer(let answer):
            writeU8(0)
            writeString(answer.url?.absoluteString ?? "")
            writeU16(UInt16(clamping: answer.status))
            writeString(answer.mimeType)
            writeOptU64(answer.size)
            writeU64(answer.offset)
            writeOptString(answer.version)
            writeBool(answer.mayBeKept)
        case .bytes(let bytes):
            writeU8(1)
            writeRawBytes(bytes)
        case .end:
            writeU8(2)
        case .failure(let failure):
            writeU8(3)
            writeU8(failure.rawValue)
        }
    }

    mutating func writeCallResponse(_ response: FyreCallResponse) {
        switch response {
        case let .value(json):
            writeU8(0)
            writeString(json)
        case let .error(error):
            writeU8(1)
            writeString(error.name.rawValue)
            writeString(error.message)
        case let .bytes(data):
            writeU8(2)
            writeRawBytes(data)
        }
    }

    mutating func writeFontFacePayload(_ payload: FyreFontFacePayload) {
        writeU64(payload.tabID)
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
        case let .editControl(nodeID, state, editRevision, isFinal, isFromUser):
            writeU8(1)
            writeU64(nodeID)
            writeControlState(state)
            writeU64(editRevision)
            writeBool(isFinal)
            writeBool(isFromUser)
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
        case let .customEvent(nodeID, name, detailJSON, isFromUser):
            writeU8(6)
            writeU64(nodeID)
            writeString(name)
            writeOptString(detailJSON)
            writeBool(isFromUser)
        case let .setValidity(nodeID, message):
            writeU8(7)
            writeU64(nodeID)
            writeOptString(message)
        }
    }

    mutating func writeClientProfile(_ profile: FyreClientProfile) {
        writeString("swiftui")
        writeString(FyreMediaType.swiftUIVML)
        writeKVList(profile.orderedParameters)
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

    mutating func writeReachability(_ state: FyreReachabilityState) {
        writeBool(state.isConnected)
        writeBool(state.isExpensive)
        writeBool(state.isConstrained)
        writeString(state.interfaceKind)
    }

    mutating func writeElementDefinitionSpec(_ spec: FyreElementDefinitionSpec) {
        writeString(spec.tagName)
        writeStringList(spec.observedAttributes)
        writeU8(spec.formRole.rawValue)
        writeStringList(spec.formRoleAttributes)
        writeU8(spec.controlStateSchema.rawValue)
        writeString(spec.valueAlias)
        writeStringList(spec.valueAttributes)
        writeStringList(spec.presenceAttributes)
        writeOptString(spec.defaultValue)
        writeBool(spec.valueIsSecret)
        writeBool(spec.sendsEachMember)
        writeStringList(spec.minAttributes)
        writeStringList(spec.maxAttributes)
        writeStringList(spec.stepAttributes)
        writeOptString(spec.defaultMin)
        writeOptString(spec.defaultMax)
        writeU32(UInt32(spec.stateAttributes.count))
        for attribute in spec.stateAttributes {
            writeU8(attribute.state.rawValue)
            writeString(attribute.name)
            writeOptString(attribute.value)
        }
        writeStringList(spec.linkAttributes)
        writeU8(spec.linkOpens.rawValue)
        writeString(spec.selectionStartAttribute)
        writeString(spec.selectionEndAttribute)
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
        writeStringList(manifest.attributeReferences)
        writeStringList(manifest.preparedModifiers)
        writeStringList(manifest.fileModifiers)
        writeStringList(manifest.nativeFunctions)
        writeStringList(manifest.capabilityIDs)
        writeKVList(manifest.validationMessages.map { ($0.key, $0.text) })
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
        writeString(info.bearerToken)
        writeU16(info.port)
    }
}

// MARK: - Wire Decoder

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
    /// u64(8) + u8(1) + str(4) + str(4) + kv(4) + cs(1) + u32(4) + opt_strlist(1) + u8(1) + u32(4) = 32.
    static let minSubtreeNodeWireBytes = 32
    /// The same for a lifecycle template: u8(1) + u8(1) + a SubtreeNode.
    static let minLifecycleTemplateWireBytes = 2 + minSubtreeNodeWireBytes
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

    mutating func readURL() throws -> URL {
        URL(string: try readString()) ?? Self.fallbackURL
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
        case 8:
            return .files(try readStringList())
        case 9:
            return .json(try readString())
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
            let preparedModifiers: FyrePreparedModifiers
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
            let preparedModifiers = FyrePreparedModifiers(rawValue: try readU8())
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
                    preparedModifiers: preparedModifiers,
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
                preparedModifiers: preparedModifiers,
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
                    preparedModifiers: finished.preparedModifiers,
                    children: finished.children
                )
            }

            if stack.isEmpty {
                return completed
            }
        }
    }

    mutating func readDocument() throws -> FyreDocument {
        let url = try readURL()
        let title = try readOptString()
        let isFromCache = try readBool()
        let clearsSavedTemplates = try readBool()
        let templateCount = try readCount()
        try checkListPrealloc(
            count: templateCount,
            maxItems: Self.maxListItems,
            minItemWireBytes: Self.minLifecycleTemplateWireBytes
        )
        var templates: [FyreDocument.LifecycleTemplate] = []
        templates.reserveCapacity(templateCount)
        for _ in 0..<templateCount {
            templates.append(try readLifecycleTemplate())
        }
        return FyreDocument(
            url: url,
            title: title,
            isFromCache: isFromCache,
            clearsSavedTemplates: clearsSavedTemplates,
            lifecycleTemplates: templates,
            root: try readSubtreeNode()
        )
    }

    mutating func readLifecycleTemplate() throws -> FyreDocument.LifecycleTemplate {
        let kind: FyreLifecycleTemplateKind
        switch try readU8() {
        case 0: kind = .launch
        case 1: kind = .connecting
        case 2: kind = .disconnected
        case 3: kind = .error
        default: throw CraneWireError.invalidTag
        }
        let presentation: FyreLifecyclePresentation
        switch try readU8() {
        case 0: presentation = .automatic
        case 1: presentation = .overlay
        case 2: presentation = .replace
        default: throw CraneWireError.invalidTag
        }
        return FyreDocument.LifecycleTemplate(kind: kind, presentation: presentation, root: try readSubtreeNode())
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
            return .resetDocument(try readDocument())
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
        case 13:
            let nodeID = try readU64()
            return .setPreparedModifiers(nodeID: nodeID, modifiers: FyrePreparedModifiers(rawValue: try readU8()))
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
        let animation = try readOptString()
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
            animation: animation,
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
        let url = try readURL()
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
            presentationHint: hint,
            isRestored: try readBool(),
            sourceNodeID: try readOptU64()
        )
    }

    mutating func readNavigationStart() throws -> FyreNavigationStart {
        FyreNavigationStart(
            tabID: try readU64(),
            url: try readURL(),
            entryKey: try readOptString(),
            presentationHint: try readPresentationHint(),
            sourceNodeID: try readOptU64()
        )
    }

    mutating func readNavigationAbort() throws -> (tabID: FyreTabID, reason: FyreNavigationAbortReason) {
        let tabID = try readU64()
        guard let reason = FyreNavigationAbortReason(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
        return (tabID: tabID, reason: reason)
    }

    mutating func readClickEnd() throws -> (tabID: FyreTabID, nodeID: FyreNodeID) { (tabID: try readU64(), nodeID: try readU64()) }

    mutating func readRefreshEnd() throws -> (tabID: FyreTabID, nodeID: FyreNodeID, hasWaited: Bool) {
        (tabID: try readU64(), nodeID: try readU64(), hasWaited: try readBool())
    }

    mutating func readNavigationFailure() throws -> (tabID: FyreTabID, failure: FyreNavigationFailure) {
        let tabID = try readU64()
        let url = try readURL()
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
        let origin = try readString()
        let message = try readString()
        let defaultText = try readString()
        let kind: FyreDialogKind
        switch kindTag {
        case 0: kind = .alert(message: message)
        case 1: kind = .confirm(message: message)
        case 2: kind = .prompt(message: message, defaultText: defaultText)
        case 3: kind = .leavePage
        case 4: kind = .sendAgain
        default: throw CraneWireError.invalidTag
        }
        return FyreDialogRequest(id: id, tabID: tabID, origin: origin, kind: kind)
    }

    mutating func readDialogResponse() throws -> FyreDialogResponse {
        let accepted = try readBool()
        let text = try readOptString()
        return accepted ? .accepted(text: text) : .dismissed
    }

    mutating func readConsolePayload() throws -> (tabID: FyreTabID, level: FyreConsoleLevel, message: String) {
        let tabID = try readU64()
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
        return (tabID: tabID, level: level, message: message)
    }

    mutating func readOpenURLRequest() throws -> FyreOpenURLRequest {
        let tabID = try readU64()
        let url = try readURL()
        guard let target = FyreOpenURLRequest.Target(rawValue: try readU8()) else {
            throw CraneWireError.invalidTag
        }
        return FyreOpenURLRequest(
            tabID: tabID, url: url, target: target, hasUserActivation: try readBool(), windowName: try readOptString(),
            windowFeatures: try readString()
        )
    }

    mutating func readCall() throws -> FyreCall {
        FyreCall(
            id: try readU64(),
            tabID: try readU64(),
            nodeID: try readU64(),
            origin: try readString(),
            url: try readURL(),
            hasUserActivation: try readBool(),
            target: try readString(),
            method: try readString(),
            argumentJSON: try readString()
        )
    }

    mutating func readCallResponse() throws -> FyreCallResponse {
        switch try readU8() {
        case 0:
            return .value(json: try readString())
        case 1:
            guard let name = FyreCallError.Name(rawValue: try readString()) else {
                throw CraneWireError.invalidTag
            }
            return .error(FyreCallError(name, try readString()))
        case 2:
            return .bytes(try readRawBytes())
        default:
            throw CraneWireError.invalidTag
        }
    }

    mutating func readCancelledRequest() throws -> FyreCancelledRequest {
        let tabID = try readU64()
        guard let kind = FyreCancelledRequest.Kind(rawValue: try readU8()) else {
            throw CraneWireError.invalidTag
        }
        return FyreCancelledRequest(tabID: tabID, kind: kind, id: try readU64())
    }

    mutating func readInvalidControls() throws -> FyreInvalidControls {
        let tabID = try readU64()
        let count = try readCount()
        try checkListPrealloc(count: count, maxItems: Self.maxListItems, minItemWireBytes: 12)
        return FyreInvalidControls(tabID: tabID, controls: try (0..<count).map { _ in
            FyreInvalidControls.Control(nodeID: try readU64(), message: try readString())
        })
    }

    mutating func readDismissal() throws -> FyreDismissal {
        FyreDismissal(tabID: try readU64(), nodeID: try readU64(), returnValue: try readOptString())
    }

    mutating func readBeforeUnload() throws -> (tabID: FyreTabID, entryIndex: Int?) {
        let tabID = try readU64()
        let entryIndex = Int(try readI32())
        return (tabID: tabID, entryIndex: entryIndex < 0 ? nil : entryIndex)
    }

    mutating func readFileOffer() throws -> FyreFileOffer {
        FyreFileOffer(
            id: try readU64(),
            tabID: try readU64(),
            url: try readURL(),
            name: try readString(),
            mimeType: try readString(),
            size: try readOptU64(),
            isAttachment: try readBool(),
            hasUserActivation: try readBool()
        )
    }

    mutating func readFileProgress() throws -> FyreFileProgress {
        let (id, tabID, received) = (try readU64(), try readU64(), try readU64())
        guard let state = FyreFileProgress.State(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
        return FyreFileProgress(id: id, tabID: tabID, received: received, state: state)
    }

    mutating func readWebFrame() throws -> FyreWebFrame {
        FyreWebFrame(url: try readURL(), policy: try readString(), referrerPolicy: try readString())
    }

    mutating func readResourceRequest() throws -> FyreResourceRequest {
        let (id, nodeID) = (try readU64(), try readU64())
        guard let kind = FyreResourceRequest.Kind(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
        return FyreResourceRequest(
            id: id,
            nodeID: nodeID,
            kind: kind,
            url: try readURL(),
            accept: try readString(),
            maxBytes: try readOptU64(),
            knownVersion: try readOptString(),
            range: try readBool() ? FyreResourceRequest.Range(offset: try readU64(), length: try readOptU64()) : nil
        )
    }

    mutating func readResourceEvent() throws -> FyreResourceEvent {
        let (id, tabID) = (try readU64(), try readU64())
        let part: FyreResourceEvent.Part
        switch try readU8() {
        case 0:
            part = .answer(FyreResourceAnswer(
                url: URL(string: try readString()),
                status: Int(try readU16()),
                mimeType: try readString(),
                size: try readOptU64(),
                offset: try readU64(),
                version: try readOptString(),
                mayBeKept: try readBool()
            ))
        case 1:
            part = .bytes(try readRawBytes())
        case 2:
            part = .end
        case 3:
            guard let failure = FyreResourceFailure(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
            part = .failure(failure)
        default:
            throw CraneWireError.invalidTag
        }
        return FyreResourceEvent(id: id, tabID: tabID, part: part)
    }

    mutating func readMeasurementRequest() throws -> (tabID: FyreTabID, mode: FyreMeasurementMode) {
        let tabID = try readU64()
        guard let mode = FyreMeasurementMode(rawValue: try readU8()) else {
            throw CraneWireError.invalidTag
        }
        return (tabID: tabID, mode: mode)
    }

    mutating func readHoverRequest() throws -> (tabID: FyreTabID, isWanted: Bool) {
        (tabID: try readU64(), isWanted: try readBool())
    }

    mutating func readFontFacePayload() throws -> FyreFontFacePayload {
        let tabID = try readU64()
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
        return FyreFontFacePayload(
            tabID: tabID,
            nodeID: nodeID,
            descriptor: FyreFontFaceDescriptor(
                family: family,
                sourceURL: sourceURL,
                weight: weight,
                style: style,
                display: display
            ),
            data: data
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
            let isFinal = try readBool()
            let isFromUser = try readBool()
            return .editControl(nodeID: nodeID, state: state, editRevision: editRevision, isFinal: isFinal, isFromUser: isFromUser)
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
            let isFromUser = try readBool()
            return .customEvent(nodeID: nodeID, name: name, detailJSON: detail, isFromUser: isFromUser)
        case 7:
            let nodeID = try readU64()
            return .setValidity(nodeID: nodeID, message: try readOptString())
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
            case 0: action = .navigate(try readString(), try readPresentationHint())
            case 1: action = .reload
            case 2: action = .goHistory(try readI64())
            case 3: action = .retry(isFromUser: try readBool())
            case 4: action = .close(promptUnload: try readBool())
            case 5: action = .returnToEntry(key: try readString(), url: try readString(), left: try readStringList())
            case 6: action = .forgetEntry(key: try readString())
            case 7: action = .stop
            case 8: action = .restoreTab(saved: try readRawBytes(), key: try readString())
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
        guard let formRole = FyreFormRole(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
        let formRoleAttributes = try readStringList()
        let schemaRaw = try readU8()
        guard let schema = FyreControlStateSchema(rawValue: schemaRaw) else {
            throw CraneWireError.invalidTag
        }
        let valueAlias = try readString()
        let valueAttributes = try readStringList()
        let presenceAttributes = try readStringList()
        let defaultValue = try readOptString()
        let valueIsSecret = try readBool()
        let sendsEachMember = try readBool()
        let minAttributes = try readStringList()
        let maxAttributes = try readStringList()
        let stepAttributes = try readStringList()
        let defaultMin = try readOptString()
        let defaultMax = try readOptString()
        let stateCount = try readCount()
        try checkListPrealloc(count: stateCount, maxItems: Self.maxListItems, minItemWireBytes: 6)
        var stateAttributes: [FyreStateAttribute] = []
        stateAttributes.reserveCapacity(stateCount)
        for _ in 0..<stateCount {
            guard let state = FyreStateAttribute.State(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
            stateAttributes.append(FyreStateAttribute(state, try readString(), value: try readOptString()))
        }
        let linkAttributes = try readStringList()
        guard let linkOpens = FyreLinkOpens(rawValue: try readU8()) else { throw CraneWireError.invalidTag }
        let selectionStartAttribute = try readString()
        let selectionEndAttribute = try readString()
        let defaultAriaRole = try readString()
        let templateSlots = try readStringList()
        let contextSpecificModifiers = try readBool()
        let jsProperties = try readStringList()
        let jsMethods = try readStringList()
        let dispatchedEvents = try readStringList()
        return FyreElementDefinitionSpec(
            tagName: tagName,
            observedAttributes: observedAttributes,
            formRole: formRole,
            formRoleAttributes: formRoleAttributes,
            controlStateSchema: schema,
            valueAlias: valueAlias,
            valueAttributes: valueAttributes,
            presenceAttributes: presenceAttributes,
            defaultValue: defaultValue,
            valueIsSecret: valueIsSecret,
            sendsEachMember: sendsEachMember,
            minAttributes: minAttributes,
            maxAttributes: maxAttributes,
            stepAttributes: stepAttributes,
            defaultMin: defaultMin,
            defaultMax: defaultMax,
            stateAttributes: stateAttributes,
            linkAttributes: linkAttributes,
            linkOpens: linkOpens,
            selectionStartAttribute: selectionStartAttribute,
            selectionEndAttribute: selectionEndAttribute,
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
        try checkListPrealloc(count: elemCount, maxItems: Self.maxListItems, minItemWireBytes: 76)
        var elements: [FyreElementDefinitionSpec] = []
        elements.reserveCapacity(elemCount)
        for _ in 0..<elemCount {
            elements.append(try readElementDefinitionSpec())
        }
        let modifiers = try readStringList()
        let attributeReferences = try readStringList()
        let preparedModifiers = try readStringList()
        let fileModifiers = try readStringList()
        let nativeFunctions = try readStringList()
        let capabilityIDs = try readStringList()
        let validationMessages = try readKVList().map { FyreValidationMessage(key: $0.key, text: $0.value) }
        try ensureFullyConsumed()
        return FyreDialectManifest(
            dialect: dialect,
            contentType: contentType,
            vssMediaType: vssMediaType,
            elements: elements,
            modifiers: modifiers,
            attributeReferences: attributeReferences,
            preparedModifiers: preparedModifiers,
            fileModifiers: fileModifiers,
            nativeFunctions: nativeFunctions,
            capabilityIDs: capabilityIDs,
            validationMessages: validationMessages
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
        let bearerToken = try readString()
        let port = try readU16()
        let info = FyreDevToolsInfo(
            inspectorURL: inspectorStr.isEmpty ? nil : URL(string: inspectorStr),
            frontendURL: frontendStr.isEmpty ? nil : URL(string: frontendStr),
            mcpURL: mcpStr.isEmpty ? nil : URL(string: mcpStr),
            bearerToken: bearerToken,
            port: port
        )
        return (active: active, info: info)
    }
}

extension FyreHostDelegate {
    /// Hands over a commit for `tabID` as it comes from the engine.
    func receiveCommit(from decoder: inout CraneWireDecoder, tabID: FyreTabID) {
        if let commit = try? decoder.readRenderCommit() {
            hostDidEmitCommit(commit)
        } else {
            hostDidFailToReadCommit(tabID: tabID)
        }
    }
}

// MARK: - Public Wire Codec Surface

/// Public deterministic binary codec helpers for `RenderCommit`, `InputEvent`,
/// `FontFacePayload`, `CSSEnv`, `DialectManifest`, and `DevToolsOptions` / `DevToolsInfo` payloads
/// exchanged with `CCraneMock`.
enum FyreWireCodec {
    /// Encodes a ``RenderCommit`` into framed bytes.
    static func encodeRenderCommit(_ commit: RenderCommit) -> Data {
        var encoder = CraneWireEncoder(capacity: 512)
        encoder.writeRenderCommit(commit)
        return Data(encoder.bytes)
    }

    /// Decodes framed bytes into a ``RenderCommit`` enforcing bounded budgets,
    /// strict UTF-8 validation, and exact buffer consumption.
    static func decodeRenderCommit(_ data: Data) throws -> RenderCommit {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            return try decoder.readRenderCommit()
        }
    }

    /// Encodes a ``FyreInputEvent`` (`0..6` strictly) into bytes.
    static func encodeInputEvent(_ event: FyreInputEvent) -> Data {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeInputEvent(event)
        return Data(encoder.bytes)
    }

    /// Decodes a standalone ``FyreInputEvent`` enforcing tags `0..6`,
    /// strict UTF-8 validation, and exact buffer consumption.
    static func decodeInputEvent(_ data: Data) throws -> FyreInputEvent {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            try decoder.checkFrameBudget()
            let event = try decoder.readInputEvent()
            try decoder.ensureFullyConsumed()
            return event
        }
    }

    /// Encodes a ``FyreDialectManifest`` into framed bytes.
    static func encodeDialectManifest(_ manifest: FyreDialectManifest) -> Data {
        var encoder = CraneWireEncoder(capacity: 1024)
        encoder.writeDialectManifest(manifest)
        return Data(encoder.bytes)
    }

    /// Decodes framed bytes into a ``FyreDialectManifest``.
    static func decodeDialectManifest(_ data: Data) throws -> FyreDialectManifest {
        try data.withUnsafeBytes { rawBuffer in
            let typed = rawBuffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: typed.baseAddress, count: typed.count)
            return try decoder.readDialectManifest()
        }
    }

    /// Encodes ``FyreDevToolsOptions`` into unframed bytes.
    static func encodeDevToolsOptions(_ options: FyreDevToolsOptions) -> Data {
        var encoder = CraneWireEncoder(capacity: 64)
        encoder.writeDevToolsOptions(options)
        return Data(encoder.bytes)
    }

    /// Decodes unframed `DevToolsInfo` bytes into an `(active, info)` tuple.
    static func decodeDevToolsInfo(_ data: Data) throws -> (active: Bool, info: FyreDevToolsInfo) {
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
    static func dialectManifestToJSON(_ manifest: FyreDialectManifest) throws -> String {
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
