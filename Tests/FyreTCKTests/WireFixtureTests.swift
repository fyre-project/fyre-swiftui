import Foundation
import Testing
import FyreBridge
@testable import FyreCraneMock

extension FyreTCKTests {
    // MARK: - Wire

    @Test("Every valid record of the kit is read as its JSON says, and written back as the same bytes")
    func validRecords() throws {
        let folder = try Self.fixtures("wire")
        let manifest = try Fixture(contentsOf: folder.appending(path: "manifest.json"))
        #expect(try manifest.number("magic_u32") == UInt64(CraneWireEncoder.wireMagic))

        let entries = try manifest.objects("valid")
        #expect(entries.count == 49)
        for entry in entries {
            let name = try entry.string("name")
            let bytes = try Data(contentsOf: folder.appending(path: entry.string("bin")))
            let json = try Fixture(contentsOf: folder.appending(path: entry.string("json")))
            try check(entry.string("record_kind"), bytes, json, name)
        }
    }

    @Test("Every invalid record of the kit is refused, for the right reason")
    func invalidRecords() throws {
        let folder = try Self.fixtures("wire")
        let entries = try Fixture(contentsOf: folder.appending(path: "manifest.json")).objects("invalid")
        #expect(entries.count == 23)
        for entry in entries {
            let name = try entry.string("name")
            let bytes = try Data(contentsOf: folder.appending(path: entry.string("bin")))
            let error = #expect(throws: CraneWireError.self, "\(name)") {
                switch try entry.string("record_kind") {
                case "RenderCommit": _ = try FyreWireCodec.decodeRenderCommit(bytes)
                case "InputEvent": _ = try FyreWireCodec.decodeInputEvent(bytes)
                case "OpenURL": _ = try decode(bytes) { try $0.readOpenURLRequest() }
                case "Call": _ = try decode(bytes) { try $0.readCall() }
                case "RequestCancelled": _ = try decode(bytes) { try $0.readCancelledRequest() }
                case "CallResponse": _ = try decode(bytes) { try $0.readCallResponse() }
                case "FileProgress": _ = try decode(bytes) { try $0.readFileProgress() }
                case "NavigationAborted": _ = try decode(bytes) { try $0.readNavigationAbort() }
                case "DialectManifest": _ = try decode(bytes) { try $0.readDialectManifest() }
                case "ResourceRequest": _ = try decode(bytes) { try $0.readResourceRequest() }
                case "WebFrame": _ = try decode(bytes) { try $0.readWebFrame() }
                case "ResourceEvent": _ = try decode(bytes) { try $0.readResourceEvent() }
                case let kind: Issue.record("There is no check for \(kind)")
                }
            }
            let names: [CraneWireError: String] = [
                .invalidMagic: "InvalidMagic",
                .invalidTag: "InvalidTag",
                .invalidUTF8: "InvalidUtf8",
                .unexpectedEOF: "UnexpectedEof",
                .limitExceeded: "LimitExceeded",
                .trailingBytes: "TrailingBytes",
            ]
            #expect(try entry.strings("expected_errors").contains(error.flatMap { names[$0] } ?? ""), "\(name)")
        }
    }

    private func check(_ kind: String, _ bytes: Data, _ json: Fixture, _ name: String) throws {
        /// `keepsBytes` is false for a record with attributes, because a dictionary has no order.
        func check<Value: Equatable>(
            _ expected: Value,
            in bytes: Data = bytes,
            keepsBytes: Bool = true,
            read: (inout CraneWireDecoder) throws -> Value,
            write: (inout CraneWireEncoder, Value) -> Void
        ) throws {
            let decoded = try decode(bytes, read)
            #expect(decoded == expected, "\(name)")
            var encoder = CraneWireEncoder()
            write(&encoder, decoded)
            if keepsBytes {
                #expect(Data(encoder.bytes) == bytes, "\(name)")
            } else {
                #expect(encoder.bytes.count == bytes.count, "\(name)")
                #expect(try decode(Data(encoder.bytes), read) == expected, "\(name)")
            }
        }

        switch kind {
        case "SubtreeNode":
            try check(json.node(), keepsBytes: false, read: { try $0.readSubtreeNode() }, write: { $0.writeSubtreeNode($1) })
        case "RenderCommit" where name == "deep_tree_2000":
            // Its JSON only describes the tree.
            let commit = try FyreWireCodec.decodeRenderCommit(bytes)
            guard case .resetDocument(let document) = commit.ops.first else {
                Issue.record("\(name) has no document")
                return
            }
            var depth = 0
            var node = document.root
            while let child = node.children.first {
                node = child
                depth += 1
            }
            #expect(depth == 2000)
            #expect(node.textValue == "deep-leaf-2000")
            #expect(try FyreWireCodec.decodeRenderCommit(FyreWireCodec.encodeRenderCommit(commit)) == commit)
        case "RenderCommit":
            try check(json.commit(), keepsBytes: false, read: { try $0.readRenderCommit() }, write: { $0.writeRenderCommit($1) })
        case "NavigationEvent":
            try check(json.navigationEvent(), read: { try $0.readNavigationEvent() }, write: { $0.writeNavigationEvent($1) })
        case "DialogRequest":
            try check(json.dialogRequest(), read: { try $0.readDialogRequest() }, write: { $0.writeDialogRequest($1) })
        case "ConsoleMessage":
            let console = try decode(bytes) { try $0.readConsolePayload() }
            #expect(try console.tabID == json.number("tab_id"))
            #expect(try console.level.rawValue == json.string("level_name"))
            #expect(try console.message == json.string("message"))
        case "NavigationFailure":
            let tabID = try json.number("tab_id")
            #expect(try decode(bytes) { try $0.readNavigationFailure().tabID } == tabID)
            try check(
                json.navigationFailure(),
                read: { try $0.readNavigationFailure().failure },
                write: { $0.writeNavigationFailure(tabID: tabID, failure: $1) }
            )
        case "FontFacePayload":
            try check(json.fontFace(), read: { try $0.readFontFacePayload() }, write: { $0.writeFontFacePayload($1) })
        case "OpenURL":
            try check(json.openURLRequest(), read: { try $0.readOpenURLRequest() }, write: { $0.writeOpenURLRequest($1) })
        case "Call":
            try check(json.call(), read: { try $0.readCall() }, write: { $0.writeCall($1) })
        case "Measure":
            let request = try decode(bytes) { try $0.readMeasurementRequest() }
            #expect(try request.tabID == json.number("tab_id"))
            #expect(try request.mode == json.choice("mode", of: [.stop, .once, .untilStopped]))
        case "Activated":
            let end = try decode(bytes) { try $0.readClickEnd() }
            #expect(try end.tabID == json.number("tab_id"))
            #expect(try end.nodeID == json.number("node_id"))
        case "TabDestroyed":
            #expect(try decode(bytes) { try $0.readU64() } == json.number("tab_id"))
        case "ClientProfile":
            let profile = try decode(bytes) { try $0.readWireClientProfile() }
            let parameters = try json.objects("params").map { (key: try $0.string("key"), value: try $0.string("value")) }
            #expect(try profile == CraneWireClientProfile(
                dialect: json.string("dialect"),
                mediaType: json.string("media_type"),
                params: parameters
            ))
        case "DialectCapabilities":
            // The order of the names says nothing, so the client writes them from sets.
            func read(_ decoder: inout CraneWireDecoder) throws -> [Set<String>] {
                [
                    [try decoder.readString()],
                    Set(try decoder.readStringList()),
                    Set(try decoder.readStringList()),
                    ["\(try decoder.readBool())"],
                ]
            }
            let probe: @Sendable (String) -> Bool = { _ in true }
            var encoder = CraneWireEncoder()
            encoder.writeDialectCapabilities(FyreDialectCapabilities(
                dialect: try json.string("dialect"),
                supportedElements: Set(try json.strings("elements")),
                supportedModifiers: Set(try json.strings("modifiers")),
                supportsModifierSignature: try json.bool("has_signature_probe") ? probe : nil
            ))
            let expected = try decode(bytes, read)
            let written = try decode(Data(encoder.bytes), read)
            #expect(written == expected)
        case "CSSEnv":
            let env = FyreCSSEnv(
                safeAreaTop: try json.double("safe_area_top"),
                safeAreaRight: try json.double("safe_area_right"),
                safeAreaBottom: try json.double("safe_area_bottom"),
                safeAreaLeft: try json.double("safe_area_left"),
                keyboardHeight: try json.double("keyboard_height")
            )
            try check(env, read: { try $0.readCSSEnv() }, write: { $0.writeCSSEnv($1) })
        case "ReachabilityState":
            let state = FyreReachabilityState(
                isConnected: try json.bool("is_connected"),
                isExpensive: try json.bool("is_expensive"),
                isConstrained: try json.bool("is_constrained"),
                interfaceKind: try json.string("interface_kind")
            )
            try check(state, read: { try $0.readReachability() }, write: { $0.writeReachability($1) })
        case "DialogResponse":
            let response: FyreDialogResponse = try json.bool("accepted") ? .accepted(text: json.optional("text")) : .dismissed
            try check(response, read: { try $0.readDialogResponse() }, write: { $0.writeDialogResponse($1) })
        case "DialectManifest":
            try check(json.dialectManifest(), read: { try $0.readDialectManifest() }, write: { $0.writeDialectManifest($1) })
        case "ControlStateBundle", "InputEventBundle", "ConnectionStateBundle", "CallResponseBundle",
             "RequestCancelledBundle", "HoverBundle", "InvalidControlsBundle", "DismissBundle", "BeforeUnloadBundle",
             "FileOfferBundle", "FileProgressBundle", "FileResponseBundle", "NavigationStartedBundle", "NavigationAbortedBundle",
             "ResourceRequestBundle", "ResourceEventBundle", "WebFrameBundle", "DevToolsOptionsBundle", "DevToolsInfoBundle", "RefreshedBundle":
            let records = try json.objects("records")
            let frames = try decode(bytes) { decoder in
                try (0..<decoder.readU32()).map { _ in try decoder.readRawBytes() }
            }
            #expect(frames.count == records.count)
            for (frame, record) in zip(frames, records) {
                switch kind {
                case "ControlStateBundle":
                    try check(record.controlState(), in: frame, read: { try $0.readControlState() }, write: { $0.writeControlState($1) })
                case "InputEventBundle":
                    try check(record.inputEvent(), in: frame, read: { try $0.readInputEvent() }, write: { $0.writeInputEvent($1) })
                case "RequestCancelledBundle":
                    try check(
                        record.cancelledRequest(),
                        in: frame,
                        read: { try $0.readCancelledRequest() },
                        write: { $0.writeCancelledRequest($1) }
                    )
                case "HoverBundle":
                    let request = try decode(frame) { try $0.readHoverRequest() }
                    #expect(try request.tabID == record.number("tab_id"))
                    #expect(try request.isWanted == record.bool("is_wanted"))
                case "InvalidControlsBundle":
                    try check(
                        record.invalidControls(),
                        in: frame,
                        read: { try $0.readInvalidControls() },
                        write: { $0.writeInvalidControls($1) }
                    )
                case "DismissBundle":
                    try check(
                        record.dismissal(), in: frame, read: { try $0.readDismissal() }, write: { $0.writeDismissal($1) }
                    )
                case "BeforeUnloadBundle":
                    let page = try decode(frame) { try $0.readBeforeUnload() }
                    let index = try record.int("entry_index")
                    #expect(try page.tabID == record.number("tab_id"))
                    #expect(page.entryIndex == (index < 0 ? nil : index))
                case "RefreshedBundle":
                    let end = try decode(frame) { try $0.readRefreshEnd() }
                    #expect(try end.tabID == record.number("tab_id"))
                    #expect(try end.nodeID == record.number("node_id"))
                    #expect(try end.hasWaited == record.bool("has_waited"))
                case "NavigationStartedBundle":
                    try check(
                        record.navigationStart(),
                        in: frame,
                        read: { try $0.readNavigationStart() },
                        write: { $0.writeNavigationStart($1) }
                    )
                case "NavigationAbortedBundle":
                    let tabID = try record.number("tab_id")
                    #expect(try decode(frame) { try $0.readNavigationAbort().tabID } == tabID)
                    try check(
                        record.abortReason(),
                        in: frame,
                        read: { try $0.readNavigationAbort().reason },
                        write: { $0.writeNavigationAbort(tabID: tabID, reason: $1) }
                    )
                case "FileOfferBundle":
                    try check(
                        record.fileOffer(), in: frame, read: { try $0.readFileOffer() }, write: { $0.writeFileOffer($1) }
                    )
                case "FileProgressBundle":
                    try check(
                        record.fileProgress(),
                        in: frame,
                        read: { try $0.readFileProgress() },
                        write: { $0.writeFileProgress($1) }
                    )
                case "FileResponseBundle":
                    try check(
                        record.optional("path", as: String.self),
                        in: frame,
                        read: { try $0.readOptString() },
                        write: { $0.writeOptString($1) }
                    )
                case "ResourceRequestBundle":
                    try check(
                        record.resourceRequest(),
                        in: frame,
                        read: { try $0.readResourceRequest() },
                        write: { $0.writeResourceRequest($1) }
                    )
                case "ResourceEventBundle":
                    try check(
                        record.resourceEvent(),
                        in: frame,
                        read: { try $0.readResourceEvent() },
                        write: { $0.writeResourceEvent($1) }
                    )
                case "WebFrameBundle":
                    // The client never sends one.
                    let expected = try FyreWebFrame(
                        url: record.url("url"), policy: record.string("policy"), referrerPolicy: record.string("referrer_policy")
                    )
                    #expect(try decode(frame) { try $0.readWebFrame() } == expected)
                case "DevToolsOptionsBundle":
                    try check(
                        record.devToolsOptions(),
                        in: frame,
                        read: { try $0.readDevToolsOptions() },
                        write: { $0.writeDevToolsOptions($1) }
                    )
                case "DevToolsInfoBundle":
                    let isActive = try record.bool("active")
                    #expect(try decode(frame) { try $0.readDevToolsInfo() }.active == isActive)
                    try check(
                        record.devToolsInfo(),
                        in: frame,
                        read: { try $0.readDevToolsInfo().info },
                        write: { $0.writeDevToolsInfo($1, active: isActive) }
                    )
                case "ConnectionStateBundle":
                    try check(
                        record.connectionState(),
                        in: frame,
                        read: { try $0.readConnectionState() },
                        write: { $0.writeConnectionState(tabID: 1, state: $1) }
                    )
                default:
                    try check(record.callResponse(), in: frame, read: { try $0.readCallResponse() }, write: { $0.writeCallResponse($1) })
                }
            }
        default:
            Issue.record("There is no check for \(kind)")
        }
    }

    private func decode<Value>(_ bytes: Data, _ read: (inout CraneWireDecoder) throws -> Value) throws -> Value {
        try bytes.withUnsafeBytes { buffer in
            let buffer = buffer.bindMemory(to: UInt8.self)
            var decoder = CraneWireDecoder(pointer: buffer.baseAddress, count: buffer.count)
            let value = try read(&decoder)
            try decoder.ensureFullyConsumed()
            return value
        }
    }
}
