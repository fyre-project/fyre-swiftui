import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock

/// What both mock hosts have for a test that plays the engine.
private protocol PlaysEngine: FyreEngineHost {
    init()
    func emitCall(_ call: FyreCall)
    func emitOpenURL(_ request: FyreOpenURLRequest)
    func emitMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode)
    func emitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String)
}

extension LocalVMLMockHost: PlaysEngine {}
extension ProgrammaticMockHost: PlaysEngine {}

/// Keeps what the engine asks for.
private final class Client: FyreHostDelegate, Sendable {
    struct Received {
        var calls: [FyreCall] = []
        var addresses: [FyreOpenURLRequest] = []
        var cancellations: [FyreCancelledRequest] = []
        var measurements: [FyreMeasurementMode] = []
        var commits: [RenderCommit] = []
        var warnings: [FyreTabID: [String]] = [:]
    }

    private let state = Mutex(Received())
    var received: Received { state.withLock { $0 } }

    func hostDidRequestCall(_ call: FyreCall) { state.withLock { $0.calls.append(call) } }
    func hostDidRequestOpenURL(_ request: FyreOpenURLRequest) { state.withLock { $0.addresses.append(request) } }
    func hostDidCancelRequest(_ request: FyreCancelledRequest) { state.withLock { $0.cancellations.append(request) } }
    func hostDidRequestMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode) {
        state.withLock { $0.measurements.append(mode) }
    }
    func hostDidEmitCommit(_ commit: RenderCommit) { state.withLock { $0.commits.append(commit) } }
    func hostDidEmitNavigation(_ event: FyreNavigationEvent) {}
    func hostDidRequestDialog(_ request: FyreDialogRequest) {}
    func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String) {
        guard level == .warning else { return }
        state.withLock { $0.warnings[tabID, default: []].append(message) }
    }
    func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String) {}
}

@Suite("What the engine asks of a client, and its answers")
struct EngineRequestTests {
    private static let hosts: [any PlaysEngine.Type] = [LocalVMLMockHost.self, ProgrammaticMockHost.self]
    private let page = URL(string: "https://app.example/orders/5")!
    private let client = Client()

    @Test("A client gets every request of the engine as it was sent", arguments: 0..<2)
    func requests(host index: Int) async throws {
        let host = Self.hosts[index].init()
        host.delegate = client
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        let call = FyreCall(
            id: 7,
            tabID: tabID,
            nodeID: 12,
            origin: "https://app.example",
            url: page,
            hasUserActivation: true,
            target: "fyre.clipboard",
            method: "write",
            argumentJSON: #"{"text":"Grüße 🚀"}"#
        )
        let address = FyreOpenURLRequest(
            tabID: tabID, url: page, target: .newWindow, hasUserActivation: true, windowName: "Grüße", windowFeatures: "width=400"
        )

        host.emitCall(call)
        host.emitOpenURL(address)
        host.emitMeasurement(tabID: tabID, mode: .untilStopped)
        host.emitMeasurement(tabID: tabID, mode: .stop)
        host.emitConsole(tabID: tabID, level: .warning, message: "From a page")
        host.emitConsole(tabID: 0, level: .warning, message: "From nobody")
        // A tab that is not there cannot ask for anything.
        host.emitMeasurement(tabID: tabID + 1, mode: .once)

        #expect(client.received.calls == [call])
        #expect(client.received.addresses == [address])
        #expect(client.received.measurements == [.untilStopped, .stop])
        #expect(client.received.warnings == [tabID: ["From a page"], 0: ["From nobody"]])
        await host.shutdown()
    }

    @Test("A page hears the first answer to its call, until it is gone")
    func answers() async throws {
        let host = LocalVMLMockHost()
        let answers = Mutex<[UInt64: [FyreCallResponse]]>([:])
        host.onCallResponse { _, callID, response in answers.withLock { $0[callID, default: []].append(response) } }
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        let responses: [FyreCallResponse] = [
            .value(json: #"{"text":"Grüße 🚀"}"#),
            .error(FyreCallError(.notAllowed, "This call needs a tap")),
            .bytes(Data([0x00, 0xFF, 0xFE, 0x80, 0xC0])),
        ]

        for (id, response) in zip(UInt64(1)..., responses) {
            host.emitCall(FyreCall(id: id, tabID: tabID, origin: "https://app.example", url: page, target: "draft"))
            await host.respondToCall(id: id, response: response)
            await host.respondToCall(id: id, response: .value(json: "null"))
        }
        await host.respondToCall(id: 99, response: .value(json: "null"))
        host.emitCall(FyreCall(id: 4, tabID: tabID, origin: "https://app.example", url: page, target: "draft"))
        await host.closeTab(tabID)
        await host.respondToCall(id: 4, response: .value(json: "null"))

        #expect(answers.withLock { $0 } == [1: [responses[0]], 2: [responses[1]], 3: [responses[2]]])
        await host.shutdown()
    }

    @Test("With a list of own sites, the engine asks the client to open any other one")
    func ownSites() async throws {
        let host = LocalVMLMockHost()
        host.delegate = client
        host.registerRoute("/", vml: "<Text>Home</Text>")
        await host.setSites(["https://app.example"])
        let tabID = try await host.createTab(initialURL: URL(string: "https://app.example/"), geometry: GeometrySnapshot())
        #expect(client.received.commits.count == 1)

        let other = URL(string: "https://news.example/")!
        await host.navigate(tabID: tabID, url: other)

        #expect(client.received.commits.count == 1)
        #expect(client.received.addresses.map(\.url) == [other])
        #expect(client.received.addresses.map(\.target) == [.browser])
        await host.shutdown()
    }

    @Test("A tap counts for five seconds, and for one website")
    func activation() async throws {
        let host = LocalVMLMockHost()
        host.delegate = client
        await host.setSites(["https://app.example"])
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        let root = try #require(host.loadVML("<Text>Home</Text>", into: tabID)?.ops.first)
        guard case .resetDocument(let document) = root else { Issue.record("No page"); return }

        let other = URL(string: "https://news.example/")!
        await host.navigate(tabID: tabID, url: other)
        await host.dispatchInput(tabID: tabID, event: .activate(nodeID: document.root.id))
        host.advanceClock(by: .seconds(4))
        await host.navigate(tabID: tabID, url: other)
        await host.navigate(tabID: tabID, url: other)
        await host.dispatchInput(tabID: tabID, event: .activate(nodeID: document.root.id))
        host.advanceClock(by: .seconds(5.5))
        await host.navigate(tabID: tabID, url: other)

        #expect(client.received.addresses.map(\.hasUserActivation) == [false, true, false, false])
        await host.shutdown()
    }

    @Test("Nobody waits for the dialogs of a covered page any more, and for its calls only when it is gone")
    func cancelledRequests() async throws {
        let host = LocalVMLMockHost()
        host.delegate = client
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        host.loadVML("<Text>Home</Text>", into: tabID)
        host.emitDialog(FyreDialogRequest(id: 7, tabID: tabID, kind: .alert(message: "Hello")))
        host.emitCall(FyreCall(id: 8, tabID: tabID, origin: "https://app.example", url: page, target: "draft"))
        let dialog = FyreCancelledRequest(tabID: tabID, kind: .dialog, id: 7)
        let call = FyreCancelledRequest(tabID: tabID, kind: .call, id: 8)

        host.loadVML("<Text>Next</Text>", into: tabID)
        #expect(client.received.cancellations == [dialog])

        await host.closeTab(tabID)
        #expect(client.received.cancellations == [dialog, call])
        await host.shutdown()
    }

    @Test("A commit carries its animation", arguments: [nil, ".bouncy"])
    func animation(_ animation: String?) async throws {
        let host = LocalVMLMockHost()
        host.delegate = client
        let tabID = try await host.createTab(initialURL: nil, geometry: GeometrySnapshot())
        host.loadVML("<Text>Home</Text>", into: tabID)

        host.emitOps(tabID: tabID, ops: [.setFocus(nodeID: nil)], animation: animation)

        #expect(client.received.commits.map(\.animation) == [nil, animation])
        await host.shutdown()
    }

    @Test("Each tab has the profile of its own window, and tab 0 stands for the tabs that open later")
    func profiles() async throws {
        let host = LocalVMLMockHost()
        host.registerDynamicRoute("/") { .vml("<Text>\($0.accept.profile.colorScheme.rawValue)</Text>") }
        let url = URL(string: "https://app.example/")!
        func shown(_ tabID: FyreTabID) -> String? {
            host.currentRoot(for: tabID).map(LocalVMLSerializer.serialize)
        }
        let light = FyreClientProfile(target: .ipados, osVersion: "26.0", colorScheme: .light)
        let dark = FyreClientProfile(target: .ipados, osVersion: "26.0", colorScheme: .dark)

        await host.setClientProfile(dark, tabID: 0)
        let first = try await host.createTab(initialURL: url, geometry: GeometrySnapshot())
        let second = try await host.createTab(initialURL: url, profile: light, geometry: GeometrySnapshot())
        #expect(shown(first)?.contains("dark") == true)
        #expect(shown(second)?.contains("light") == true)

        await host.setClientProfile(light, tabID: first)
        await host.setClientProfile(dark, tabID: second)
        await host.reload(tabID: first)
        await host.reload(tabID: second)
        #expect(shown(first)?.contains("light") == true)
        #expect(shown(second)?.contains("dark") == true)
        await host.shutdown()
    }
}
