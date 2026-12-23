import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("What a page asks the app, and what it hears back", .oneAtATime)
@MainActor
struct PageMessageTests {
    /// Native code that takes as long as the test wants.
    @MainActor
    private final class SlowCode {
        private var waiting: CheckedContinuation<Void, Never>?
        var isRunning: Bool { waiting != nil }

        func run() async {
            await withCheckedContinuation { waiting = $0 }
        }

        func finish() {
            waiting.take()?.resume()
        }
    }

    private func openPage(_ registry: FyreElementRegistry) async throws -> (FyreEngine, FyreTabSession, LocalVMLMockHost, CallingPage) {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<VStack><Text>Hello</Text></VStack>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.store.root != nil })
        return (engine, session, host, CallingPage(host: host, tabID: session.id))
    }

    @Test("A page gets the result, the bytes or the error of native code")
    func answers() async throws {
        struct Failure: Error {}
        let registry = FyreElementRegistry.standard()
        registry.registerFunction("double") { try $0.argument(as: Int.self) * 2 }
        registry.registerFunction("thumbnail") { _ in Data([1, 2, 3]) }
        registry.registerFunction("done") { _ in }
        registry.registerFunction("delete") { _ in throw FyreCallError(.notAllowed, "Not yours.") }
        registry.registerFunction("fail") { _ in throw Failure() }
        let (engine, session, _, page) = try await openPage(registry)

        #expect(await page.call("double", "", "21") == .value(json: "42"))
        #expect(await page.call("done") == .value(json: "null"))
        #expect(await page.call("thumbnail") == .bytes(Data([1, 2, 3])))
        #expect(await page.call("delete") == .error(FyreCallError(.notAllowed, "Not yours.")))
        guard case .error(let wrong) = await page.call("double", "", #""two""#) else { Issue.record("No error"); return }
        #expect(wrong.name == .data)
        guard case .error(let failure) = await page.call("fail") else { Issue.record("No error"); return }
        #expect(failure.name == .operation)
        guard case .error(let missing) = await page.call("nothing") else { Issue.record("No error"); return }
        #expect(missing.name == .notFound)
        await engine.closeTab(session)
        await engine.shutdown()
    }

    @Test("A native function learns who calls, and can refuse")
    func caller() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerFunction("pause") { call in
            guard call.hasUserActivation else { throw FyreCallError(.notAllowed, "Tap first.") }
            return [call.origin, call.url.absoluteString, call.element?.tagName ?? "no element"]
        }
        let (engine, session, _, page) = try await openPage(registry)
        let text = try #require(session.store.root?.children.first?.children.first)

        #expect(await page.call("pause", nodeID: text.id) == .value(json: #"["https://app.example","https://app.example/","Text"]"#))
        #expect(await page.call("pause") == .value(json: #"["https://app.example","https://app.example/","no element"]"#))
        #expect(await page.call("pause", hasUserActivation: false) == .error(FyreCallError(.notAllowed, "Tap first.")))
        await engine.shutdown()
    }

    @Test("A page can call the methods of a capability that only this app has")
    func customCapability() async throws {
        struct Printer: FyreCustomCapability {
            let capabilityID = "com.example.printer"

            func respond(to call: FyrePageCall) async throws -> (any Encodable)? {
                guard call.method == "print" else { throw FyreCallError(.notFound, "No method \(call.method).") }
                return try call.argument(as: [String: Int].self)["copies"]
            }
        }
        let registry = FyreElementRegistry.standard()
        registry.registerCapability(Printer())
        let (engine, session, _, page) = try await openPage(registry)

        #expect(await page.call("com.example.printer", "print", #"{"copies":2}"#) == .value(json: "2"))
        #expect(await page.call("com.example.printer", "print") == .value(json: "null"))
        #expect(await page.call("com.example.printer", "scan") == .error(FyreCallError(.notFound, "No method scan.")))
        await engine.closeTab(session)
        await engine.shutdown()
    }

    @Test("A date passes from a page to the app and back as in JavaScript")
    func dates() async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerFunction("postpone") { try $0.argument(as: Date.self) + 60 }
        let (engine, session, _, page) = try await openPage(registry)

        #expect(await page.call("postpone", "", #""2026-12-22T10:00:00.000Z""#) == .value(json: #""2026-12-22T10:01:00Z""#))
        await engine.closeTab(session)
        await engine.shutdown()
    }

    @Test("Nothing waits for slow native code")
    func slowCode() async throws {
        let slow = SlowCode()
        let registry = FyreElementRegistry.standard()
        registry.registerFunction("slow") { _ in await slow.run(); return 1 }
        registry.registerFunction("fast") { _ in 2 }
        let (engine, session, host, page) = try await openPage(registry)
        let inputs = Mutex<[FyreInputEvent]>([])
        host.onInput { _, _, event in inputs.withLock { $0.append(event) } }

        let slowCall = page.startCall("slow")
        #expect(await waitUntil { slow.isRunning })
        #expect(await page.call("fast") == .value(json: "2"))
        session.activate(1)
        #expect(await waitUntil { inputs.withLock { $0.contains(.activate(nodeID: 1)) } })
        #expect(page.answer(to: slowCall) == nil)

        slow.finish()
        #expect(await waitUntil { page.answer(to: slowCall) == .value(json: "1") })
        await engine.shutdown()
    }

    @Test("A page that is gone gets no answer")
    func closedTab() async throws {
        let slow = SlowCode()
        let registry = FyreElementRegistry.standard()
        registry.registerFunction("slow") { _ in await slow.run(); return 1 }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack"))])
        #expect(await waitUntil { session.store.root != nil })
        func call(id: UInt64, _ name: String, in session: FyreTabSession) {
            host.emitCall(FyreCall(
                id: id,
                tabID: session.id,
                nodeID: 0,
                origin: "https://app.example",
                url: URL(string: "https://app.example/")!,
                hasUserActivation: true,
                target: name,
                method: "",
                argumentJSON: "null"
            ))
        }
        call(id: 1, "slow", in: session)
        #expect(await waitUntil { slow.isRunning })
        await engine.closeTab(session)
        slow.finish()

        // The answer to a call of another tab comes later than one to the closed tab would.
        let other = try await engine.openTab()
        call(id: 2, "nothing", in: other)
        #expect(await waitUntil { !host.recordedCallResponses.isEmpty })
        #expect(host.recordedCallResponses.map(\.callID) == [2])
        await engine.shutdown()
    }

    @Test("The work for a page stops when the page goes away, and nobody gets an answer")
    func cancelledCall() async throws {
        let registry = FyreElementRegistry.standard()
        let never = AsyncStream<Void>.makeStream()
        var hasStarted = false
        var hasStopped = false
        registry.registerFunction("wait") { _ in
            hasStarted = true
            for await _ in never.stream {}
            hasStopped = true
        }
        registry.registerFunction("next") { _ in 1 }
        let (engine, session, host, page) = try await openPage(registry)
        host.registerRoute("/next", vml: "<Text>Next</Text>")

        let call = page.startCall("wait")
        #expect(await waitUntil { hasStarted })
        session.navigate(to: URL(string: "https://app.example/next")!)
        #expect(await waitUntil { hasStopped })
        // The answer to the page that waits would come first.
        #expect(await page.call("next") == .value(json: "1"))
        #expect(page.answer(to: call) == nil)
        await engine.shutdown()
    }

    #if DEBUG
    @Test("A warning of the engine shows at the tab that has caused it")
    func warnings() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let first = try await engine.openTab()
        let second = try await engine.openTab()
        host.emitConsole(tabID: second.id, level: .warning, message: "Unknown value")
        #expect(await waitUntil { second.debugDiagnostics.contains { $0.message == "Unknown value" } })
        #expect(first.debugDiagnostics.isEmpty)
        #expect(engine.consoleDiagnostics.isEmpty)
        await engine.shutdown()
    }
    #endif

    @Test("The engine hears where the elements are when it asks")
    func measurement() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        for mode in [FyreMeasurementMode.once, .untilStopped] {
            let answers = host.layoutUpdateCount
            host.emitMeasurement(tabID: session.id, mode: mode)
            #expect(await waitUntil { host.layoutUpdateCount > answers })
        }
        await engine.shutdown()
    }
}
