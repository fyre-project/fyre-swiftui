import Foundation
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Lost and Broken Commits

    @Test("The client repairs a lost commit, and applies each commit as a whole or not at all")
    @MainActor
    func repairScenarios() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("store/sequence_and_atomicity.json")).objects("scenarios")
        #expect(scenarios.count == 29)
        for scenario in scenarios {
            try await run(scenario, id: scenario.string("id"))
        }
    }

    @MainActor
    private func run(_ scenario: Fixture, id: String) async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        let time = ManualTime()
        session.sleep = time.wait(for:)
        for (index, step) in try scenario.objects("steps").enumerated() {
            let place: Comment = "\(id), step \(index + 1)"
            session.clearDiagnostics()
            if let milliseconds = try step.optional("wait_ms", as: Int.self) {
                await time.pass(.milliseconds(milliseconds))
            } else if let file = try step.optional("undecodable_commit", as: String.self) {
                let bytes = try Data(contentsOf: Self.fixtures("wire").appending(path: file))
                bytes.withUnsafeBytes { buffer in
                    let pointer = buffer.bindMemory(to: UInt8.self).baseAddress
                    var decoder = CraneWireDecoder(pointer: pointer, count: buffer.count)
                    host.delegate?.receiveCommit(from: &decoder, tabID: session.id)
                }
                #expect(await waitUntil { !session.debugDiagnostics.isEmpty }, place)
            } else {
                session.receiveCommit(try step.object("commit").commit(tabID: session.id))
            }

            // Requests leave the client one after the other, so a request for a copy is there before this event.
            let events = host.recordedInputs.count
            session.dispatchCustomEvent(1, name: "last")
            #expect(await waitUntil { host.recordedInputs.count > events }, place)

            let expected = try step.object("expected")
            #expect(host.resyncRequestCount == (try expected.int("resync_requests")), place)
            #expect(String(session.store.lastSequence) == (try expected.string("last_applied_sequence_str")), place)
            let isRefused = try expected.optional("result") == "refused"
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

/// Time that only passes when a test says so.
@MainActor
private final class ManualTime {
    private var now = Duration.zero
    private var ends: [UUID: Duration] = [:]

    func wait(for duration: Duration) async {
        let id = UUID()
        let end = now + duration
        ends[id] = end
        _ = await waitUntil(timeout: .seconds(3600)) { self.now >= end }
        ends[id] = nil
    }

    /// Returns when everybody whose time is up has gone on.
    func pass(_ duration: Duration) async {
        now += duration
        #expect(await waitUntil { self.ends.values.allSatisfy { $0 > self.now } })
    }
}
