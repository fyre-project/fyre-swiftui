import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreMotion
@testable import FyreNotifications
import FyreTestSupport

/// Checks this client against every fixture of the conformance kit, `fyre-tck`.
///
/// The fixtures in `fyre-tck` next to this file are a copy of one commit of the kit. `scripts/tck.sh` names that
/// commit and updates the copy.
@Suite("Conformance kit", .oneAtATime)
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

        var description: String {
            switch self {
            case .noFixtures(let path):
                "There is no copy of fyre-tck in \(path). Correct FYRE_TCK_DIR, or run ./scripts/tck.sh sync."
            }
        }
    }

    /// One folder of fixtures.
    static func fixtures(_ folder: String) throws -> URL {
        try tckDirectory().appending(path: "fixtures/\(folder)")
    }

    // MARK: - Store

    @Test("All 7 store/sequence_and_atomicity.json conformance vectors pass")
    @MainActor
    func storeSequenceAndAtomicityConformance() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("store/sequence_and_atomicity.json")).fields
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
                let commit = try Fixture(commits[0]).commit(tabID: session.id)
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

                #expect(session.store.apply(try Fixture(commits[0]).commit(tabID: session.id)) == .applied)
                #expect(session.store.apply(try Fixture(commits[1]).commit(tabID: session.id)) == .ignoredDuplicate)
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "title") == "first")

                // Also verify FyreTabSession does not request resync on duplicate sequence.
                session.receiveCommit(try Fixture(commits[1]).commit(tabID: session.id))
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 0)
                await engine.shutdown()

            case "seq_gap_rejected_no_mutation":
                let host = ProgrammaticMockHost()
                let engine = FyreEngine(host: host, registry: .standard())
                let session = try await engine.openTab()
                let commits = try #require(testCase["commits"] as? [[String: Any]])

                session.receiveCommit(try Fixture(commits[0]).commit(tabID: session.id))
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "state") == "clean")

                session.receiveCommit(try Fixture(commits[1]).commit(tabID: session.id))
                #expect(session.store.lastSequence == 1)
                #expect(session.store.node(for: 1)?.attributeValue(for: "state") == "clean")
                #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" })
                await engine.closeTab(session)
                #expect(host.resyncRequestCount == 1)
                await engine.shutdown()

            case "seq_u64_max_wraps_to_1":
                let store = FyreNodeStore()
                let initialTree = try Fixture(testCase).object("initial_tree").node()
                let initSeq = try #require((testCase["initial_last_sequence_str"] as? String).flatMap(UInt64.init))
                #expect(initSeq == UInt64.max)
                #expect(store.apply(RenderCommit(tabID: 1, sequence: initSeq, ops: [.resetDocument(root: initialTree)])) == .applied)
                #expect(store.lastSequence == UInt64.max)

                let steps = try #require(testCase["steps"] as? [[String: Any]])
                for step in steps {
                    let stepName = try #require(step["name"] as? String)
                    let commit = try Fixture(step).object("commit").commit(tabID: 1)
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
                let setupCommit = try Fixture(testCase).object("setup_commit").commit(tabID: session.id)
                let failingCommit = try Fixture(testCase).object("failing_commit").commit(tabID: session.id)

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

                    session.receiveCommit(try Fixture(setupObj).commit(tabID: session.id))
                    let failingCommit = try Fixture(subcase).object("failing_commit").commit(tabID: session.id)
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
                    if case let .editControl(evNodeID, _, rev, _, _) = recorded.event {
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
                    let op = try Fixture(step).object("incoming_op").renderOp()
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
}
