import Foundation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreMotion
@testable import FyreNotifications
import FyreTestSupport

/// Checks this client against every fixture of the conformance kit, `fyre-tck`.
///
/// The fixtures in `fyre-tck` next to this file are a copy of one release of the kit. `scripts/tck.sh` names that
/// release and updates the copy.
@Suite("Fyre TCK Conformance Suite (v1.2.0 / crane-mock v0.3.0)", .oneAtATime)
struct FyreTCKTests {
    // MARK: - Fixtures

    @Test("Without FYRE_TCK_DIR, the fixtures are the ones that come with the tests")
    func bundledFixtures() throws {
        let directory = try Self.tckDirectory(environment: [:])
        #expect(directory.path.hasPrefix(Bundle.module.bundlePath))
    }

    @Test("FYRE_TCK_DIR names another copy of the kit")
    func otherFixtures() throws {
        let bundled = try Self.tckDirectory(environment: [:])
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: bundled, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }

        #expect(try Self.tckDirectory(environment: ["FYRE_TCK_DIR": copy.path]).path == copy.path)
    }

    @Test("A FYRE_TCK_DIR without fixtures is an error, and does not fall back to other fixtures")
    func missingFixtures() {
        #expect(throws: TCKError.noFixtures(in: "/nowhere")) {
            try Self.tckDirectory(environment: ["FYRE_TCK_DIR": "/nowhere"])
        }
    }

    /// The kit to check against: the one `FYRE_TCK_DIR` names, or else the copy that comes with the tests.
    private static func tckDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> URL {
        let directory = if let path = environment["FYRE_TCK_DIR"], !path.isEmpty {
            URL(filePath: path)
        } else {
            (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appending(path: "fyre-tck")
        }
        let manifest = directory.appending(path: "fixtures/wire/manifest.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            throw TCKError.noFixtures(in: directory.path)
        }
        return directory
    }

    private enum TCKError: Error, Equatable, CustomStringConvertible {
        case noFixtures(in: String)
        case invalidFixtureJSON(String)

        var description: String {
            switch self {
            case .noFixtures(let path):
                "There is no copy of fyre-tck in \(path). Correct FYRE_TCK_DIR, or run ./scripts/tck.sh sync."
            case .invalidFixtureJSON(let path):
                "Invalid JSON fixture at \(path)"
            }
        }
    }

    private static func loadJSONObject(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TCKError.invalidFixtureJSON(url.path)
        }
        return obj
    }

    private static func readUInt32LE(from data: Data, at offset: inout Int) throws -> UInt32 {
        guard offset + 4 <= data.count else {
            throw CraneWireError.unexpectedEOF
        }
        let b0 = UInt32(data[data.startIndex + offset])
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
        let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
        offset += 4
        return b0 | b1 | b2 | b3
    }

    private static func hexEncode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 1. crane-mock v0.3.0 Runtime Version & Wire Fixtures (7 Valid + 8 Invalid)

    @Test("crane-mock library reports v0.3.0 and all 7 valid + 8 invalid wire fixtures conform 100%")
    func wireConformanceAllFixtures() throws {
        #expect(FyreWireCodec.craneMockVersion == "0.3.0")

        let tckDir = try Self.tckDirectory()
        let wireDir = tckDir.appendingPathComponent("fixtures/wire", isDirectory: true)
        let manifest = try Self.loadJSONObject(wireDir.appendingPathComponent("manifest.json"))

        #expect(manifest["crane_mock_version"] as? String == "0.3.0")
        #expect(manifest["client_spec_version"] as? String == "1.2.0")

        // Verify all 7 valid binary wire fixtures decode, match semantic JSON assertions, and round-trip cleanly.
        let validEntries = try #require(manifest["valid"] as? [[String: Any]])
        #expect(validEntries.count == 7)

        for entry in validEntries {
            let name = try #require(entry["name"] as? String)
            let binName = try #require(entry["bin"] as? String)
            let jsonName = try #require(entry["json"] as? String)
            let kind = try #require(entry["record_kind"] as? String)
            let expectedByteLen = try #require(entry["byte_length"] as? Int)

            let binData = try Data(contentsOf: wireDir.appendingPathComponent(binName))
            #expect(binData.count == expectedByteLen, "Fixture '\(name)' byte_length mismatch")
            let meta = try Self.loadJSONObject(wireDir.appendingPathComponent(jsonName))

            switch kind {
            case "RenderCommit":
                let commit = try FyreWireCodec.decodeRenderCommit(binData)
                let expectedTabID = (meta["tab_id"] as? NSNumber)?.uint64Value
                #expect(commit.tabID == expectedTabID, "Fixture '\(name)' tab_id mismatch")

                if let seqStr = meta["sequence_str"] as? String, let expectedSeq = UInt64(seqStr) {
                    #expect(commit.sequence == expectedSeq, "Fixture '\(name)' sequence_str mismatch")
                } else if let expectedSeq = (meta["sequence"] as? NSNumber)?.uint64Value {
                    #expect(commit.sequence == expectedSeq, "Fixture '\(name)' sequence mismatch")
                }

                if name == "render_commit_basic" {
                    #expect(commit.styleTable == ["padding(16)", "foregroundStyle(#007AFF)", "cornerRadius(12)"])
                    #expect(commit.ops.count == 5)
                    if case let .setControlState(nodeID, state, ackRev) = commit.ops[2] {
                        #expect(nodeID == 4)
                        #expect(state == .text(value: "Fyre 🚀", selectionStart: 7, selectionEnd: 7))
                        #expect(ackRev == 42)
                    } else {
                        Issue.record("Expected setControlState op[2] in render_commit_basic")
                    }
                    if case let .setControlState(nodeID, state, ackRev) = commit.ops[3] {
                        #expect(nodeID == 5)
                        #expect(state == .checked(true))
                        #expect(ackRev == 0)
                    } else {
                        Issue.record("Expected setControlState op[3] in render_commit_basic")
                    }
                } else if name == "render_commit_u64_max" {
                    #expect(commit.sequence == UInt64.max)
                } else if name == "deep_tree_2000" {
                    #expect(commit.ops.count == 1)
                    guard case let .resetDocument(root) = commit.ops[0] else {
                        Issue.record("Expected resetDocument in deep_tree_2000")
                        return
                    }
                    var cursor = root
                    var depth = 0
                    while let child = cursor.children.first {
                        cursor = child
                        depth += 1
                    }
                    #expect(depth == 2000)
                    #expect(cursor.id == 2001)
                    #expect(cursor.textValue == "deep-leaf-2000")
                }

                // Re-encode and decode round-trip equality.
                let reencoded = FyreWireCodec.encodeRenderCommit(commit)
                let roundTripped = try FyreWireCodec.decodeRenderCommit(reencoded)
                #expect(roundTripped == commit, "RenderCommit round-trip mismatch for '\(name)'")

            case "InputEventBundle":
                var offset = 0
                let count = try Self.readUInt32LE(from: binData, at: &offset)
                let expectedEvents = try #require(meta["events"] as? [[String: Any]])
                #expect(Int(count) == expectedEvents.count)
                #expect(count == 7)

                var decodedEvents: [FyreInputEvent] = []
                for idx in 0..<Int(count) {
                    let frameLen = Int(try Self.readUInt32LE(from: binData, at: &offset))
                    guard offset + frameLen <= binData.count else {
                        Issue.record("Truncated InputEvent frame \(idx)")
                        return
                    }
                    let frameSlice = Data(binData[offset..<(offset + frameLen)])
                    offset += frameLen
                    let decoded = try FyreWireCodec.decodeInputEvent(frameSlice)
                    decodedEvents.append(decoded)

                    // Byte-exact re-encoding parity with crane-mock v0.3.0!
                    let reencoded = FyreWireCodec.encodeInputEvent(decoded)
                    #expect(reencoded == frameSlice, "InputEvent[\(idx)] re-encode bytes diverged from crane-mock v0.3.0")
                }
                #expect(offset == binData.count)

                #expect(decodedEvents[0] == .activate(nodeID: 42))
                #expect(decodedEvents[1] == .editControl(
                    nodeID: 4,
                    state: .text(value: "hello", selectionStart: 5, selectionEnd: 5),
                    editRevision: 7
                ))
                #expect(decodedEvents[2] == .key(
                    nodeID: 4,
                    key: "Enter",
                    code: "Enter",
                    isDown: true,
                    modifiers: [.shift, .command] // bitmask 1 | 8 = 9
                ))
                #expect(decodedEvents[3] == .ime(nodeID: 4, phase: .update, text: "にほん"))
                #expect(decodedEvents[4] == .focus(nodeID: nil))
                #expect(decodedEvents[5] == .hover(nodeID: 42, isHovering: true))
                #expect(decodedEvents[6] == .customEvent(
                    nodeID: 99,
                    name: "dismiss",
                    detailJSON: "{\"reason\":\"escape\"}"
                ))

                // Also confirm IME phase 3 (cancel) and key modifier bit 16 (repeat) round-trip cleanly.
                let cancelEvent = FyreInputEvent.ime(nodeID: 4, phase: .cancel, text: "")
                #expect(try FyreWireCodec.decodeInputEvent(FyreWireCodec.encodeInputEvent(cancelEvent)) == cancelEvent)
                let repeatKey = FyreInputEvent.key(nodeID: nil, key: "a", code: "KeyA", isDown: true, modifiers: [.repeat, .control])
                #expect(try FyreWireCodec.decodeInputEvent(FyreWireCodec.encodeInputEvent(repeatKey)) == repeatKey)

            case "FontFacePayload":
                let payload = try FyreWireCodec.decodeFontFacePayload(binData)
                #expect(payload.nodeID == (meta["node_id"] as? NSNumber)?.uint64Value)
                #expect(payload.descriptor.family == meta["family"] as? String)
                #expect(payload.descriptor.weight.rawValue == (meta["weight"] as? NSNumber)?.intValue)
                #expect(payload.descriptor.style == .normal)
                #expect(payload.descriptor.display == .swap)
                #expect(payload.descriptor.sourceURL?.absoluteString == meta["src_url"] as? String)
                let fontBytes = try #require(payload.data)
                #expect(fontBytes.count == meta["font_bytes_len"] as? Int)
                #expect(Self.hexEncode(fontBytes) == meta["font_bytes_hex"] as? String)

                // Exact byte-for-byte round-trip (preserving raw non-UTF-8 binary bytes 0xFF 0xFE).
                let reencoded = FyreWireCodec.encodeFontFacePayload(payload)
                #expect(reencoded == binData)

            case "CSSEnv":
                let env = try FyreWireCodec.decodeCSSEnv(binData)
                #expect(env.safeAreaTop == meta["safe_area_top"] as? Double)
                #expect(env.safeAreaRight == meta["safe_area_right"] as? Double)
                #expect(env.safeAreaBottom == meta["safe_area_bottom"] as? Double)
                #expect(env.safeAreaLeft == meta["safe_area_left"] as? Double)
                #expect(env.keyboardHeight == meta["keyboard_height"] as? Double)

                let reencoded = FyreWireCodec.encodeCSSEnv(env)
                #expect(reencoded == binData)

            case "DialectManifest":
                let decoded = try FyreWireCodec.decodeDialectManifest(binData)
                #expect(decoded.dialect == meta["dialect"] as? String)
                #expect(decoded.contentType == meta["content_type"] as? String)
                #expect(decoded.vssMediaType == meta["vss_media_type"] as? String)
                #expect(decoded.elements.map(\.tagName) == ["VStack", "Link", "Title", "TextField"])
                #expect(decoded.modifiers == meta["modifiers"] as? [String])
                #expect(decoded.nativeFunctions == meta["native_functions"] as? [String])
                #expect(decoded.capabilityIDs == meta["capability_ids"] as? [String])

                let reencoded = FyreWireCodec.encodeDialectManifest(decoded)
                #expect(reencoded == binData)

            default:
                Issue.record("Unhandled wire fixture record_kind: \(kind)")
            }
        }

        // Verify all 8 invalid binary wire fixtures are strictly rejected with matching error class.
        let invalidEntries = try #require(manifest["invalid"] as? [[String: Any]])
        #expect(invalidEntries.count == 8)

        for entry in invalidEntries {
            let name = try #require(entry["name"] as? String)
            let binName = try #require(entry["bin"] as? String)
            let kind = try #require(entry["record_kind"] as? String)
            let expectedErrors = try #require(entry["expected_errors"] as? [String])
            let binData = try Data(contentsOf: wireDir.appendingPathComponent(binName))

            do {
                switch kind {
                case "RenderCommit":
                    _ = try FyreWireCodec.decodeRenderCommit(binData)
                case "InputEvent":
                    _ = try FyreWireCodec.decodeInputEvent(binData)
                default:
                    Issue.record("Unhandled invalid wire record_kind: \(kind)")
                }
                Issue.record("Invalid wire fixture '\(name)' MUST throw an error")
            } catch let error as CraneWireError {
                let errorName: String
                switch error {
                case .invalidMagic: errorName = "InvalidMagic"
                case .invalidTag: errorName = "InvalidTag"
                case .invalidUTF8: errorName = "InvalidUtf8"
                case .unexpectedEOF: errorName = "UnexpectedEof"
                case .limitExceeded: errorName = "LimitExceeded"
                case .trailingBytes: errorName = "TrailingBytes"
                }
                #expect(
                    expectedErrors.contains(errorName),
                    "Invalid fixture '\(name)' threw '\(errorName)', expected one of \(expectedErrors)"
                )
            }
        }
    }

    // MARK: - 2. Store Sequence, Wraparound, Atomic Rollback & Unidirectional Control State

    @Test("All 7 store/sequence_and_atomicity.json conformance vectors pass")
    @MainActor
    func storeSequenceAndAtomicityConformance() async throws {
        let tckDir = try Self.tckDirectory()
        let fixture = try Self.loadJSONObject(
            tckDir.appendingPathComponent("fixtures/store/sequence_and_atomicity.json")
        )
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(cases.count == 7)

        for testCase in cases {
            let caseID = try #require(testCase["id"] as? String)
            switch caseID {
            case "seq_zero_rejected":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let commits = try #require(testCase["commits"] as? [[String: Any]])
                let commit = try Self.parseCommit(commits[0], tabID: session.id)
                session.receiveCommit(commit)

                #expect(session.store.lastSequence == 0)
                #expect(session.store.root == nil)
                #expect(session.store.nodeCount == 0)
                #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" })
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 1)
                await engine.shutdown()

            case "seq_duplicate_ignored":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let commits = try #require(testCase["commits"] as? [[String: Any]])

                #expect(session.store.apply(try Self.parseCommit(commits[0], tabID: session.id)) == .applied)
                #expect(session.store.apply(try Self.parseCommit(commits[1], tabID: session.id)) == .ignoredDuplicate)
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "title") == "first")

                // Also verify FyreTabSession does not request resync on duplicate sequence.
                session.receiveCommit(try Self.parseCommit(commits[1], tabID: session.id))
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 0)
                await engine.shutdown()

            case "seq_gap_rejected_no_mutation":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let commits = try #require(testCase["commits"] as? [[String: Any]])

                session.receiveCommit(try Self.parseCommit(commits[0], tabID: session.id))
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "state") == "clean")

                session.receiveCommit(try Self.parseCommit(commits[1], tabID: session.id))
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "state") == "clean")
                #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" })
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 1)
                await engine.shutdown()

            case "seq_u64_max_wraps_to_1":
                let store = FyreNodeStore()
                let initialTree = try Self.parseSubtreeNode(try #require(testCase["initial_tree"] as? [String: Any]))
                let initSeq = try #require((testCase["initial_last_sequence_str"] as? String).flatMap(UInt64.init))
                #expect(initSeq == UInt64.max)
                #expect(store.apply(RenderCommit(tabID: 1, sequence: initSeq, ops: [.resetDocument(root: initialTree)])) == .applied)
                #expect(store.lastSequence == UInt64.max)

                let steps = try #require(testCase["steps"] as? [[String: Any]])
                for step in steps {
                    let stepName = try #require(step["name"] as? String)
                    let commit = try Self.parseCommit(try #require(step["commit"] as? [String: Any]), tabID: 1)
                    let expectedAccepted = try #require(step["expected_accepted"] as? Bool)
                    let expectedLastSeq = try #require((step["expected_last_sequence_str"] as? String).flatMap(UInt64.init))
                    let expectedStepAttr = try #require(step["expected_attr_step"] as? String)

                    let result = store.apply(commit)
                    #expect((result == .applied) == expectedAccepted, "Step '\(stepName)' acceptance mismatch")
                    #expect(store.lastSequence == expectedLastSeq, "Step '\(stepName)' lastSequence mismatch")
                    #expect(store.node(for: 1)?.attributeValue(for: "step") == expectedStepAttr)
                }

            case "atomic_batch_rollback_duplicate_id":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let setupCommit = try Self.parseCommit(try #require(testCase["setup_commit"] as? [String: Any]), tabID: session.id)
                let failingCommit = try Self.parseCommit(try #require(testCase["failing_commit"] as? [String: Any]), tabID: session.id)

                session.receiveCommit(setupCommit)
                #expect(session.store.lastSequence == 1)

                session.receiveCommit(failingCommit)
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "k") == nil)
                #expect(session.store.node(for: 1)?.children.isEmpty == true)
                #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" })
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 1)
                await engine.shutdown()

            case "atomic_batch_rollback_cycle":
                let setupObj = try #require(testCase["setup_commit"] as? [String: Any])
                let subcases = try #require(testCase["subcases"] as? [[String: Any]])
                for subcase in subcases {
                    let subName = try #require(subcase["name"] as? String)
                    let host = ProgrammaticMockHost()
                    let engine = FyreEngine(host: host, registry: .standard())
                    let session = try await engine.openTab()

                    session.receiveCommit(try Self.parseCommit(setupObj, tabID: session.id))
                    let failingCommit = try Self.parseCommit(try #require(subcase["failing_commit"] as? [String: Any]), tabID: session.id)
                    session.receiveCommit(failingCommit)

                    #expect(session.store.lastSequence == 1, "Subcase '\(subName)' mutated lastSequence")
                    #expect(session.store.node(for: 2)?.attributeValue(for: "mutated") == nil, "Subcase '\(subName)' leaked setAttribute")
                    #expect(session.store.node(for: 3) == nil)
                    #expect(session.store.node(for: 10) == nil)
                    #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" })
                    await engine.closeTab(session)
                    #expect(host.resyncRequestCount == 1)
                    await engine.shutdown()
                }

            case "unidirectional_no_local_attr_mutation":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let nodeID = try #require((testCase["node_id"] as? NSNumber)?.uint64Value)
                let initialAttrs = try #require(testCase["initial_attributes"] as? [String: String])

                let root = FyreSubtreeNode(
                    id: 1,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(
                            id: nodeID,
                            kind: .element,
                            tagName: "TextField",
                            attributes: initialAttrs,
                            controlState: .text(value: "initial", selectionStart: 7, selectionEnd: 7)
                        ),
                    ]
                )
                session.receiveCommit(RenderCommit(tabID: session.id, sequence: 1, ops: [.resetDocument(root: root)]))
                let node = try #require(session.store.node(for: nodeID))

                let localEdits = try #require(testCase["local_edits"] as? [[String: Any]])
                for edit in localEdits {
                    let text = try #require(edit["text"] as? String)
                    let sel = try #require(edit["selection_utf16"] as? [Int])
                    session.editControl(nodeID, state: .text(value: text, selectionStart: sel[0], selectionEnd: sel[1]))
                }

                // DOM attributes MUST remain completely untouched after local edits.
                #expect(node.attributes == initialAttrs)

                // Wait for outbound events to reach host and confirm tags [1, 1] and edit_revisions [1, 2].
                #expect(await waitUntil { host.recordedInputs.count == 2 })
                for (idx, recorded) in host.recordedInputs.enumerated() {
                    let encoded = FyreWireCodec.encodeInputEvent(recorded.event)
                    #expect(encoded.first == 1, "Expected InputEvent tag 1 (edit_control)")
                    #expect(encoded.first != 7, "Forbidden tag 7 emitted")
                    if case let .editControl(evNodeID, _, rev) = recorded.event {
                        #expect(evNodeID == nodeID)
                        #expect(rev == UInt64(idx + 1))
                    } else {
                        Issue.record("Expected .editControl event")
                    }
                }

                // Apply reconciliation steps: stale rev 1 ignored, matching rev 2 accepted, rev 0 overrides.
                let reconSteps = try #require(testCase["reconciliation_steps"] as? [[String: Any]])
                var seq: UInt64 = 2
                for step in reconSteps {
                    let stepName = try #require(step["name"] as? String)
                    let opObj = try #require(step["incoming_op"] as? [String: Any])
                    let op = try Self.parseOp(opObj)
                    session.receiveCommit(RenderCommit(tabID: session.id, sequence: seq, ops: [op]))
                    seq += 1

                    let expectedText = try #require(step["expected_displayed_text"] as? String)
                    let expectedSel = try #require(step["expected_selection_utf16"] as? [Int])
                    #expect(
                        node.controlState == .text(value: expectedText, selectionStart: expectedSel[0], selectionEnd: expectedSel[1]),
                        "Reconciliation step '\(stepName)' failed: got \(node.controlState)"
                    )
                }

                await engine.closeTab(session)
                await engine.shutdown()

            default:
                Issue.record("Unhandled store fixture case: \(caseID)")
            }
        }
    }

    // MARK: - 3. Security URL Matrix & Font Extension Allowlist

    @Test("All 26 URL vectors across 6 contexts and all 14 font extension vectors conform 100%")
    func securityURLAndFontExtensionConformance() throws {
        let tckDir = try Self.tckDirectory()
        let fixture = try Self.loadJSONObject(
            tckDir.appendingPathComponent("fixtures/security/url_and_injection.json")
        )

        let vectors = try #require(fixture["url_vectors"] as? [[String: Any]])
        #expect(vectors.count == 26)

        for vector in vectors {
            let rawURL = try #require(vector["url"] as? String)
            let category = try #require(vector["category"] as? String)
            let allowedContexts = try #require(vector["allowed_contexts"] as? [String])
            let deniedContexts = try #require(vector["denied_contexts"] as? [String])

            for ctxRaw in allowedContexts {
                let ctx = try #require(FyreNode.FyreURLContext(rawValue: ctxRaw))
                let sanitized = FyreNode.sanitizedURL(from: rawURL, context: ctx)
                #expect(
                    sanitized != nil,
                    "Expected URL '\(rawURL)' (\(category)) to be ALLOWED in context '\(ctxRaw)'"
                )
            }
            for ctxRaw in deniedContexts {
                let ctx = try #require(FyreNode.FyreURLContext(rawValue: ctxRaw))
                let sanitized = FyreNode.sanitizedURL(from: rawURL, context: ctx)
                #expect(
                    sanitized == nil,
                    "Expected URL '\(rawURL)' (\(category)) to be DENIED in context '\(ctxRaw)', got \(String(describing: sanitized))"
                )
            }
        }

        // Also verify FyreDeepLinkConfiguration and FyreWindowCoordinator reject file://, userinfo, traversal.
        let deepLinkConfig = FyreDeepLinkConfiguration()
        #expect(deepLinkConfig.resolve(URL(string: "file:///etc/passwd")!) == nil)
        #expect(deepLinkConfig.resolve(URL(string: "https://user:pass@example.com/secret")!) == nil)
        #expect(deepLinkConfig.resolve(URL(string: "https://example.com/path?a=1")!) != nil)

        // Verify all 14 font extension vectors.
        let extConfig = try #require(fixture["font_extension_allowlist"] as? [String: Any])
        let allowedExts = try #require(extConfig["allowed"] as? [String])
        let deniedExts = try #require(extConfig["denied"] as? [String])
        #expect(allowedExts.count == 4)
        #expect(deniedExts.count == 10)

        for ext in allowedExts {
            #expect(FyreNode.isAllowedFontExtension(ext) == true, "Expected font extension '\(ext)' to be allowed")
        }
        for ext in deniedExts {
            #expect(FyreNode.isAllowedFontExtension(ext) == false, "Expected font extension '\(ext)' to be denied")
        }
    }

    // MARK: - 4. Canonical 7 Capabilities Contract Conformance

    @Test("All 7 canonical capabilities match fixtures/capabilities/schemas.json strictly")
    @MainActor
    func capabilitiesSchemaConformance() async throws {
        let tckDir = try Self.tckDirectory()
        let fixture = try Self.loadJSONObject(
            tckDir.appendingPathComponent("fixtures/capabilities/schemas.json")
        )
        let canonicalIDs = try #require(fixture["canonical_ids"] as? [String])
        let forbiddenAliases = Set(try #require(fixture["forbidden_alias_ids"] as? [String]))

        let swiftIDs = [
            FyreCapabilityID.clipboard,
            FyreCapabilityID.filePicker,
            FyreCapabilityID.share,
            FyreCapabilityID.haptics,
            FyreCapabilityID.geolocation,
            FyreCapabilityID.motion,
            FyreCapabilityID.notifications,
        ]
        #expect(swiftIDs == canonicalIDs)
        for id in swiftIDs {
            #expect(!forbiddenAliases.contains(id))
        }

        // 1. fyre.clipboard: read -> {"text": string|null}, write -> {"ok": bool}
        let clipboard = FyreClipboardProvider(read: { "hello" }, write: { _ in true })
        let clipRead = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(clipboard, method: "read", payloadJSON: Data("{}".utf8))
        )
        #expect(clipRead["text"] as? String == "hello")
        let clipWrite = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(clipboard, method: "write", payloadJSON: Data("{\"text\":\"abc\"}".utf8))
        )
        #expect(clipWrite["ok"] as? Bool == true)

        // 2. fyre.filePicker: pick -> {"files":[...],"cancelled":bool}; forbidden list/listDirectory/readdir/scan -> error
        let coordinator = FyreFilePickerCoordinator()
        coordinator.cancelAll()
        let filePicker = FyreFilePickerProvider(coordinator: coordinator)
        let pickRes = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(filePicker, method: "pick", payloadJSON: Data("{}".utf8))
        )
        #expect(pickRes["files"] is [[String: Any]])
        #expect(pickRes["cancelled"] as? Bool == true)
        for forbidden in ["list", "listDirectory", "readdir", "scan"] {
            let errRes = try Self.decodeJSONDict(
                await FyreEngine.dispatchCapability(filePicker, method: forbidden, payloadJSON: Data("{}".utf8))
            )
            #expect(errRes["error"] is String, "fyre.filePicker.\(forbidden) MUST return structured JSON error")
        }

        // 3. fyre.share: rejects file://, javascript:, intent://; allows https:// -> {"shared":bool,"cancelled":bool}
        let share = FyreShareProvider(share: { _, _, _ in true })
        for badURL in ["file:///etc/passwd", "javascript:alert(1)", "intent://scan/#Intent;end", "data:text/html,hi"] {
            let errRes = try Self.decodeJSONDict(
                await FyreEngine.dispatchCapability(share, method: "share", payloadJSON: Data("{\"url\":\"\(badURL)\"}".utf8))
            )
            #expect(errRes["error"] is String, "fyre.share MUST reject '\(badURL)'")
        }
        let shareOK = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(share, method: "share", payloadJSON: Data("{\"title\":\"Fyre\",\"url\":\"https://fyre.dev\"}".utf8))
        )
        #expect(shareOK["shared"] as? Bool == true)
        #expect(shareOK["cancelled"] as? Bool == false)

        // 4. fyre.haptics: trigger({"style":...}) -> {"ok": true}
        let haptics = FyreHapticsProvider(perform: { _ in })
        for style in ["light", "medium", "heavy", "selection", "success", "warning", "error"] {
            let res = try Self.decodeJSONDict(
                await FyreEngine.dispatchCapability(haptics, method: "trigger", payloadJSON: Data("{\"style\":\"\(style)\"}".utf8))
            )
            #expect(res["ok"] as? Bool == true)
        }

        // 5. fyre.geolocation: unavailable -> {"error":"unavailable"}, valid coords -> finite + timestamp, NaN -> error
        let unavailableGeo = FyreLocationProvider(requestPosition: { nil })
        let geoErr = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(unavailableGeo, method: "getCurrentPosition", payloadJSON: Data("{}".utf8))
        )
        #expect(geoErr["error"] as? String == "unavailable")

        let nanGeo = FyreLocationProvider(requestPosition: {
            FyreGeolocationCoordinates(latitude: .nan, longitude: 0, accuracy: 5)
        })
        let geoNanErr = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(nanGeo, method: "getCurrentPosition", payloadJSON: Data("{}".utf8))
        )
        #expect(geoNanErr["error"] as? String == "unavailable")

        let validGeo = FyreLocationProvider(requestPosition: {
            FyreGeolocationCoordinates(latitude: 42.3601, longitude: -71.0589, accuracy: 8.0)
        })
        let geoOK = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(validGeo, method: "getCurrentPosition", payloadJSON: Data("{}".utf8))
        )
        #expect(geoOK["latitude"] as? Double == 42.3601)
        #expect(geoOK["longitude"] as? Double == -71.0589)
        #expect(geoOK["accuracy"] as? Double == 8.0)
        #expect(geoOK["timestamp"] != nil)

        // 6. fyre.motion: unavailable -> {"error":"unavailable"}, valid -> nested acceleration + rotationRate + timestamp
        let unavailableMotion = FyreMotionProvider(sample: { nil })
        let motionErr = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(unavailableMotion, method: "requestCurrentMotion", payloadJSON: Data("{}".utf8))
        )
        #expect(motionErr["error"] as? String == "unavailable")

        let infMotion = FyreMotionProvider(sample: {
            FyreDeviceMotionSnapshot(accelerationX: .infinity, timestamp: 1.0)
        })
        let motionInfErr = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(infMotion, method: "requestCurrentMotion", payloadJSON: Data("{}".utf8))
        )
        #expect(motionInfErr["error"] as? String == "unavailable")

        let validMotion = FyreMotionProvider(sample: {
            FyreDeviceMotionSnapshot(
                accelerationX: 0.1, accelerationY: 0.2, accelerationZ: -9.8,
                rotationRateAlpha: 0.01, rotationRateBeta: 0.02, rotationRateGamma: 0.03,
                timestamp: 1234.5
            )
        })
        let motionOK = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(validMotion, method: "requestCurrentMotion", payloadJSON: Data("{}".utf8))
        )
        let accel = try #require(motionOK["acceleration"] as? [String: Double])
        let rot = try #require(motionOK["rotationRate"] as? [String: Double])
        #expect(accel["x"] == 0.1 && accel["y"] == 0.2 && accel["z"] == -9.8)
        #expect(rot["alpha"] == 0.01 && rot["beta"] == 0.02 && rot["gamma"] == 0.03)
        #expect(motionOK["timestamp"] as? Double == 1234.5)

        // 7. fyre.notifications: requestPermission -> {"status":"granted"|"denied"}, post -> {"delivered":true,"id":string}
        struct StubNotifClient: FyreNotificationCenterClient {
            let granted: Bool
            func requestAuthorization() async throws -> Bool { granted }
            func scheduleNotification(identifier: String, title: String, body: String) async throws {}
        }
        let notif = FyreNotificationProvider(client: StubNotifClient(granted: true))
        let permOK = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(notif, method: "requestPermission", payloadJSON: Data("{}".utf8))
        )
        #expect(permOK["status"] as? String == "granted")
        let postOK = try Self.decodeJSONDict(
            await FyreEngine.dispatchCapability(notif, method: "post", payloadJSON: Data("{\"id\":\"n1\",\"title\":\"Hi\",\"body\":\"World\"}".utf8))
        )
        #expect(postOK["delivered"] as? Bool == true)
        #expect(postOK["id"] as? String == "n1")
    }

    // MARK: - 5. VSS 1.1.0 & Reserved Tag Conformance

    @Test("All 5 VSS conformance vectors pass and lowercase reserved envelope tags are rejected")
    @MainActor
    func vssAndReservedEnvelopeTagConformance() async throws {
        // Confirm FyreElementRegistry rejects all 9 exact lowercase reserved envelope tags while allowing PascalCase.
        let reg = FyreElementRegistry()
        for reserved in FyreElementRegistry.reservedEnvelopeTags {
            reg.registerView(reserved) { _ in SwiftUI.EmptyView() }
            #expect(reg.hasView(for: reserved) == false, "Reserved lowercase tag '<\(reserved)>' MUST be rejected")
        }
        reg.registerView("Link") { _ in SwiftUI.EmptyView() }
        reg.registerView("Title") { _ in SwiftUI.EmptyView() }
        #expect(reg.hasView(for: "Link") == true)
        #expect(reg.hasView(for: "Title") == true)

        let tckDir = try Self.tckDirectory()
        let fixture = try Self.loadJSONObject(
            tckDir.appendingPathComponent("fixtures/vss/vss_conformance.json")
        )
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(cases.count == 5)

        for testCase in cases {
            let caseID = try #require(testCase["id"] as? String)
            if let subcases = testCase["subcases"] as? [[String: Any]] {
                for sub in subcases {
                    let subName = try #require(sub["name"] as? String)
                    let vml = try #require(sub["vml"] as? String)
                    let vss = try #require(sub["vss"] as? String)
                    let expected = try #require(sub["expected"] as? [String: Any])
                    let expectedByID = try #require(expected["resolved_styles_by_id"] as? [String: [String]])

                    let stylesByID = try await Self.resolveVSSViaHost(vml: vml, vss: vss, capabilities: nil)
                    for (id, expectedStyles) in expectedByID {
                        #expect(stylesByID[id] == expectedStyles, "VSS subcase '\(caseID)/\(subName)' mismatch for #\(id)")
                    }
                }
                continue
            }

            let vml = try #require(testCase["vml"] as? String)
            let vss = try #require(testCase["vss"] as? String)
            let expected = try #require(testCase["expected"] as? [String: Any])
            let expectedByID = try #require(expected["resolved_styles_by_id"] as? [String: [String]])

            var customCaps: FyreDialectCapabilities?
            if let capsObj = testCase["capabilities"] as? [String: Any] {
                let elements = Set(capsObj["supported_elements"] as? [String] ?? [])
                let modifiers = Set(capsObj["supported_modifiers"] as? [String] ?? [])
                let probeResponses = capsObj["probe_responses"] as? [String: Bool] ?? [:]
                customCaps = FyreDialectCapabilities(
                    dialect: "swiftui",
                    supportedElements: elements,
                    supportedModifiers: modifiers,
                    supportsModifierSignature: { query in probeResponses[query] ?? false }
                )
            }

            let stylesByID = try await Self.resolveVSSViaHost(vml: vml, vss: vss, capabilities: customCaps)
            for (id, expectedStyles) in expectedByID {
                #expect(stylesByID[id] == expectedStyles, "VSS case '\(caseID)' mismatch for #\(id)")
            }
        }
    }

    // MARK: - Helpers

    private static func decodeJSONDict(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor
    private static func resolveVSSViaHost(
        vml: String,
        vss: String,
        capabilities: FyreDialectCapabilities?
    ) async throws -> [String: [String]] {
        let host = LocalVMLMockHost()
        if let capabilities {
            await host.setDialectCapabilities(capabilities)
        }
        let engine = FyreEngine(host: host, registry: .standard())
        if let capabilities {
            try await engine.start()
            await host.setDialectCapabilities(capabilities)
        }
        let session = try await engine.openTab()

        host.registerStylesheet("/styles/app.vss", vss: vss)

        // Link the registered external stylesheet so VSS constructs containing `<`
        // (such as `type(<color>)` in `attr(...)`) never collide with XML parsing.
        let fullVML: String
        if vml.contains("/styles/app.vss") {
            fullVML = vml
        } else if vml.contains("</head>") {
            fullVML = vml.replacingOccurrences(
                of: "</head>",
                with: "<link rel=\"stylesheet\" type=\"text/swiftui+vss\" href=\"/styles/app.vss\"/>\n</head>"
            )
        } else {
            fullVML = "<vml><head><link rel=\"stylesheet\" type=\"text/swiftui+vss\" href=\"/styles/app.vss\"/></head><body>\n\(vml)\n</body></vml>"
        }

        _ = host.loadVML(fullVML, into: session.id, url: URL(string: "https://tck.fyre.local/vss")!)
        #expect(await waitUntil { session.store.root != nil })

        var result: [String: [String]] = [:]
        if let root = session.store.root {
            var stack: [FyreNode] = [root]
            while let current = stack.popLast() {
                if let explicitID = current.explicitID, !explicitID.isEmpty {
                    result[explicitID] = current.resolvedStyleStatements ?? []
                }
                for child in current.children.reversed() {
                    stack.append(child)
                }
            }
        }

        await engine.closeTab(session)
        await engine.shutdown()
        return result
    }

    private static func parseCommit(_ obj: [String: Any], tabID: FyreTabID) throws -> RenderCommit {
        let seq: UInt64
        if let s = obj["sequence_str"] as? String, let parsed = UInt64(s) {
            seq = parsed
        } else {
            seq = try #require((obj["sequence"] as? NSNumber)?.uint64Value)
        }
        let opsRaw = try #require(obj["ops"] as? [[String: Any]])
        let ops = try opsRaw.map(parseOp)
        return RenderCommit(tabID: tabID, sequence: seq, ops: ops)
    }

    private static func parseOp(_ obj: [String: Any]) throws -> RenderOp {
        let opKind = try #require(obj["op"] as? String)
        switch opKind {
        case "reset_document":
            let root = try parseSubtreeNode(try #require(obj["root"] as? [String: Any]))
            return .resetDocument(root: root)
        case "insert_subtree":
            let parentID = try #require((obj["parent_id"] as? NSNumber)?.uint64Value)
            let prevID = (obj["previous_sibling_id"] as? NSNumber)?.uint64Value
            let node = try parseSubtreeNode(try #require(obj["node"] as? [String: Any]))
            return .insertSubtree(parentID: parentID, previousSiblingID: prevID, node: node)
        case "remove_node":
            let nodeID = try #require((obj["node_id"] as? NSNumber)?.uint64Value)
            return .removeNode(nodeID: nodeID)
        case "set_attribute":
            let nodeID = try #require((obj["node_id"] as? NSNumber)?.uint64Value)
            let name = try #require(obj["name"] as? String)
            let value = try #require(obj["value"] as? String)
            return .setAttribute(nodeID: nodeID, name: name, value: value)
        case "set_control_state":
            let nodeID = try #require((obj["node_id"] as? NSNumber)?.uint64Value)
            let stateObj = try #require(obj["state"] as? [String: Any])
            let ackRev = (obj["acknowledged_edit_revision"] as? NSNumber)?.uint64Value ?? 0
            let kind = try #require(stateObj["kind"] as? String)
            let state: FyreControlState
            switch kind {
            case "text":
                state = .text(
                    value: stateObj["value"] as? String ?? "",
                    selectionStart: stateObj["selection_start"] as? Int,
                    selectionEnd: stateObj["selection_end"] as? Int
                )
            case "checked":
                state = .checked(stateObj["value"] as? Bool ?? false)
            default:
                state = .none
            }
            return .setControlState(nodeID: nodeID, state: state, acknowledgedEditRevision: ackRev)
        default:
            throw TCKError.invalidFixtureJSON("Unknown op: \(opKind)")
        }
    }

    private static func parseSubtreeNode(_ obj: [String: Any]) throws -> FyreSubtreeNode {
        let id = try #require((obj["id"] as? NSNumber)?.uint64Value)
        let kindRaw = (obj["kind"] as? NSNumber)?.uint8Value ?? 1
        let kind = FyreNodeKind(rawValue: kindRaw) ?? .element
        let tagName = obj["tag_name"] as? String ?? ""
        let textValue = obj["text_value"] as? String ?? ""
        var attrs: [String: String] = [:]
        if let attrList = obj["attributes"] as? [[String: Any]] {
            for entry in attrList {
                if let k = entry["key"] as? String, let v = entry["value"] as? String {
                    attrs[k] = v
                }
            }
        }
        let rawChildren = obj["children"] as? [[String: Any]] ?? []
        let children = try rawChildren.map(parseSubtreeNode)
        return FyreSubtreeNode(
            id: id,
            kind: kind,
            tagName: tagName,
            textValue: textValue,
            attributes: attrs,
            children: children
        )
    }
}
