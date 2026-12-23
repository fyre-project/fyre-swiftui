import SwiftUI

/// Sends the events of a geometry modifier, at most one in 33 ms. The last value is always sent.
@MainActor
struct ThrottledEventSender: DynamicProperty {
    private static var interval: Duration { .milliseconds(33) }

    private var events = FyreEventSender(isFromUser: false)

    @State private var lastSendTime: ContinuousClock.Instant?
    @State private var lastSent: [String: Double]?
    @State private var pending: Task<Void, Never>?

    /// Read this in `body`, as with ``FyreEventSender/send``. A value that was sent last is not sent again.
    var send: @MainActor (_ name: String, _ detail: [String: Double]) -> Void {
        let send = events.send
        let isMuted = events.isMuted
        return { name, detail in
            guard !isMuted, detail != lastSent || pending != nil else { return }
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
                        guard detail != lastSent else { return }
                        lastSendTime = .now
                        lastSent = detail
                        send(name, detail)
                    }
                    return
                }
            }

            lastSendTime = .now
            lastSent = detail
            send(name, detail)
        }
    }

    /// Drops a value that still waits, when the view goes away.
    func cancel() {
        pending?.cancel()
        pending = nil
    }
}
