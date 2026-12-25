import Foundation
import Testing
import FyreBridge
import FyreSwiftUI

/// An app with an engine of its own. It does not import FyreCraneMock, and this target does not depend on it. So it also has nothing
/// from FyreTestSupport, which does.
@MainActor
@Suite("An app with its own engine", .serialized)
final class OwnEngineTests {
    private let host = CounterEngine()
    private let home = FileManager.default.temporaryDirectory.appending(path: "fyre-own-engine-\(UUID())")

    /// Leaves the files of the user alone.
    init() { setenv("CFFIXED_USER_HOME", home.path, 1) }

    deinit { try? FileManager.default.removeItem(at: home) }

    @Test("The client shows the page of the engine, and the engine hears of a tap")
    func page() async throws {
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://counter.example/"))
        let hasStarted = await waitUntil { self.number(in: session) == "0" }
        #expect(hasStarted)
        #expect(session.url?.host() == "counter.example")
        session.activate(CounterEngine.buttonID)
        let hasCounted = await waitUntil { self.number(in: session) == "1" }
        #expect(hasCounted)
        await engine.shutdown()
    }

    @Test("The engine reads the screens of the app by its own rules")
    func screensOfTheApp() async {
        let engine = FyreEngine(host: host, bundledTemplates: "No connection")
        #expect(host.screens == ["No connection"])
        await engine.shutdown()
    }

    /// The names of its functions would be in the file.
    @Test("The mock engine is not in this program")
    func noMock() throws {
        let program = try #require(Bundle(for: CounterEngine.self).executableURL)
        let name = ["crane", "mock", "host"].joined(separator: "_")
        #expect(try Data(contentsOf: program, options: .alwaysMapped).range(of: Data(name.utf8)) == nil)
    }

    private func number(in session: FyreTabSession) -> String? { session.store.node(for: CounterEngine.numberID)?.textValue }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(60)
        while !condition() {
            guard ContinuousClock.now < end else { return false }
            await Task.yield()
        }
        return true
    }
}
