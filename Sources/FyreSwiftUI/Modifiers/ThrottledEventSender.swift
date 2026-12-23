import SwiftUI
import FyreBridge

/// Sends the events of a geometry modifier, at most one in 33 ms. The last value is always sent.
@MainActor
struct ThrottledEventSender: DynamicProperty {
    /// What a modifier has measured. When the user comes back to a page, its elements can have new nodes, and the page
    /// behind them has not heard anything yet. So the same measure of another node is something new.
    struct Report: Equatable, Sendable {
        let nodeID: FyreNodeID
        let detail: [String: Double]
    }

    private static var interval: Duration { .milliseconds(33) }

    private var events = FyreEventSender(isFromUser: false)

    @State private var lastSendTime: ContinuousClock.Instant?
    @State private var lastSent: Report?
    @State private var pending: Task<Void, Never>?

    /// The node for a ``Report``, or `nil` while there is nothing to send to. Read it in `body`.
    var nodeID: FyreNodeID? { events.nodeID }

    /// Read this in `body`, as with ``FyreEventSender/send``. A report that was sent last is not sent again.
    var send: @MainActor (_ name: String, _ report: Report) -> Void {
        let send = events.send
        return { name, report in
            guard report != lastSent || pending != nil else { return }
            pending?.cancel()
            pending = nil

            if let last = lastSendTime {
                let elapsed = last.duration(to: .now)
                if elapsed < Self.interval {
                    let remaining = max(.milliseconds(1), Self.interval - elapsed)
                    pending = Task { @MainActor in
                        do {
                            try await Task.sleep(for: remaining)
                        } catch {
                            return
                        }
                        // On a busy device, a newer value can go out between the end of the wait and here.
                        guard !Task.isCancelled else { return }
                        pending = nil
                        guard report != lastSent else { return }
                        lastSendTime = .now
                        lastSent = report
                        send(name, report.detail)
                    }
                    return
                }
            }

            lastSendTime = .now
            lastSent = report
            send(name, report.detail)
        }
    }

    /// Drops a value that still waits, when the view goes away.
    func cancel() {
        pending?.cancel()
        pending = nil
    }
}
