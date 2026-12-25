import Foundation
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

extension LocalVMLMockHost {
    /// Waits until the engine has got everything that the client has sent for a tab so far. Without this, a script or a server that
    /// a test plays can be faster than what the user has just done.
    @MainActor
    public func catchUp(with session: FyreTabSession) async {
        final class Arrival: Sendable {
            let hasCome = Atomic(false)
        }
        let (arrival, name) = (Arrival(), "caught-up-\(UUID())")
        onInput { _, _, event in
            if case .customEvent(_, name, _, _) = event { arrival.hasCome.store(true, ordering: .relaxed) }
        }
        session.dispatchCustomEvent(0, name: name)
        let hasCome = await waitUntil { arrival.hasCome.load(ordering: .relaxed) }
        if !hasCome { Issue.record("The engine has not got everything from the client") }
    }
}

/// Calls the app as the script of a page does, and hears the answers.
@MainActor
public final class CallingPage {
    private let host: LocalVMLMockHost
    private let tabID: FyreTabID
    private let answers = Answers()
    /// The pages of all tabs count together, as in the engine.
    private static var lastCallID: UInt64 = 0

    private final class Answers: Sendable {
        let byCall = Mutex<[UInt64: FyreCallResponse]>([:])
    }

    public init(host: LocalVMLMockHost, tabID: FyreTabID) {
        self.host = host
        self.tabID = tabID
        host.onCallResponse { [answers] _, callID, response in
            answers.byCall.withLock { $0[callID] = response }
        }
    }

    /// Makes a call and returns its ID.
    public func startCall(
        _ target: String,
        _ method: String = "",
        _ argumentJSON: String = "null",
        nodeID: FyreNodeID = 0,
        origin: String = "https://app.example",
        hasUserActivation: Bool = true
    ) -> UInt64 {
        Self.lastCallID += 1
        let callID = Self.lastCallID
        host.emitCall(FyreCall(
            id: callID,
            tabID: tabID,
            nodeID: nodeID,
            origin: origin,
            url: URL(string: "https://app.example/")!,
            hasUserActivation: hasUserActivation,
            target: target,
            method: method,
            argumentJSON: argumentJSON
        ))
        return callID
    }

    /// What the page has heard so far.
    public func answer(to callID: UInt64) -> FyreCallResponse? {
        answers.byCall.withLock { $0[callID] }
    }

    /// Makes a call and waits for the answer.
    public func call(
        _ target: String,
        _ method: String = "",
        _ argumentJSON: String = "null",
        nodeID: FyreNodeID = 0,
        origin: String = "https://app.example",
        hasUserActivation: Bool = true
    ) async -> FyreCallResponse? {
        let callID = startCall(
            target,
            method,
            argumentJSON,
            nodeID: nodeID,
            origin: origin,
            hasUserActivation: hasUserActivation
        )
        _ = await waitUntil { self.answer(to: callID) != nil }
        return answer(to: callID)
    }
}
