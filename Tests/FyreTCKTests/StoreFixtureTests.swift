import Foundation
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Lost and Broken Commits

    /// Why the client does not follow a scenario yet.
    private static func knownProblem(with id: String) -> Comment? {
        let repairs = [
            "copy_with_an_old_number_is_ignored", "repeated_number_is_ignored", "one_gap_leads_to_one_request",
            "asks_again_after_5_seconds",
        ]
        if repairs.contains(id) { return "The client asks for more copies than it needs (#41)" }
        let halves = [
            "first_commit_must_be_a_copy", "undecodable_commit_leads_to_one_request", "unknown_",
            "previous_sibling_of_another_parent",
            "parent_that_cannot_have_children", "index_outside_of_the_style_table", "node_removed_earlier_in_the_commit",
        ]
        return halves.contains { id.hasPrefix($0) } ? "The client applies a part of a broken commit (#42)" : nil
    }

    @Test("The client repairs a lost commit, and applies each commit as a whole or not at all")
    @MainActor
    func repairScenarios() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("store/sequence_and_atomicity.json")).objects("scenarios")
        #expect(scenarios.count == 29)
        for scenario in scenarios {
            let id = try scenario.string("id")
            let problem = Self.knownProblem(with: id)
            try await withKnownIssue(problem) {
                try await run(scenario, id: id)
            } when: {
                problem != nil
            }
        }
    }

    @MainActor
    private func run(_ scenario: Fixture, id: String) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        for (index, step) in try scenario.objects("steps").enumerated() {
            let place: Comment = "\(id), step \(index + 1)"
            guard step.has("commit") else {
                Issue.record("\(place): the client hears nothing about \(step.fields.keys.sorted())")
                break
            }
            session.clearDiagnostics()
            session.receiveCommit(try step.object("commit").commit(tabID: session.id))

            // Requests leave the client one after the other, so a request for a copy is there before this event.
            let events = host.recordedInputs.count
            session.dispatchCustomEvent(1, name: "last")
            #expect(await waitUntil { host.recordedInputs.count > events }, place)

            let expected = try step.object("expected")
            #expect(host.resyncRequestCount == (try expected.int("resync_requests")), place)
            #expect(String(session.store.lastSequence) == (try expected.string("last_applied_sequence_str")), place)
            let isRefused = try expected.string("result") == "refused"
            #expect(session.debugDiagnostics.contains { $0.code == "FYRE-BRIDGE-001" } == isRefused, place)

            let nodes = try expected.object("nodes")
            #expect(session.store.nodeCount == nodes.fields.count, place)
            for key in nodes.fields.keys {
                let expected = try nodes.object(key)
                let node = try #require(session.store.node(for: FyreNodeID(key) ?? 0), place)
                #expect(node.attributes == (try expected.get("attributes")), place)
                #expect(node.textValue == (try expected.string("text")), place)
                #expect(node.resolvedStyleStatements == (try expected.optional("styles")), place)
                #expect(node.children.map(\.id) == (try expected.get("children", as: [NSNumber].self).map(\.uint64Value)), place)
            }
        }
        await engine.shutdown()
    }
}
