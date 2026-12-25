#if os(macOS)
import Observation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A page in a window that nobody sees. The test is the engine and the user.
@MainActor
final class PageInWindow {
    /// Shows a number next to the page. Once it shows, everything that happened to the page before shows, too.
    @Observable
    final class Clock {
        var time = 0
        @ObservationIgnored var shownTime = 0
    }

    struct Content: View {
        let session: FyreTabSession
        let clock: Clock

        var body: some View {
            SwiftUI.VStack {
                FyreView(session: session)
                SwiftUI.Text("\(clock.time)")
                    .onChange(of: clock.time) { clock.shownTime = clock.time }
            }
        }
    }

    let host = ProgrammaticMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<Content>
    private let clock = Clock()

    init(registry: FyreElementRegistry = .standard(), size: CGSize = CGSize(width: 300, height: 200)) async throws {
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab()
        window = HostedWindow(Content(session: session, clock: clock), size: size)
    }

    func receive(_ ops: [RenderOp]) {
        let sequence = FyreNodeStore.nextSequence(after: session.store.lastSequence)
        session.receiveCommit(RenderCommit(tabID: session.id, sequence: sequence, ops: ops))
    }

    /// Waits until everything that has happened so far shows, and has reached the engine.
    func settle() async {
        for _ in 0..<2 {
            clock.time += 1
            #expect(await waitUntil { self.clock.shownTime == self.clock.time })
        }
        let last = "settled \(clock.time)"
        session.dispatchCustomEvent(1, name: last)
        #expect(await waitUntil {
            self.host.recordedInputs.contains { $0.event == .customEvent(nodeID: 1, name: last, detailJSON: nil) }
        })
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}
#endif
