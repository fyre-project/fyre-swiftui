import Foundation
import Synchronization
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreLocation
import FyreMotion
import FyreNotifications
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Calls From a Page

    /// Calls that the client does not answer correctly yet.
    private static func knownProblem(with testCase: Fixture) throws -> Comment? {
        let call = try testCase.object("call")
        if try testCase.object("expected").optional("diagnostic") == "FYRE-CALL-001" {
            return "Nobody checks who calls, and whether the user has tapped (#21)"
        }
        if ["fyre.files", "fyre.filePicker"].contains(try call.string("target")) {
            return try call.string("method") == "list" ? nil : "A page cannot work with files (#73)"
        }
        if try testCase.string("id") == "location_refuses" || testCase.string("id") == "motion_refuses" {
            return "A provider cannot say that the user has refused (#69)"
        }
        return nil
    }

    @Test("Each call from a page gets the one answer that the kit expects")
    @MainActor
    func pageCalls() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("calls/page_calls.json"))
        #expect(try Set(fixture.object("error_names").fields.keys) == Set(FyreCallError.Name.allCases.map(\.rawValue)))

        let cases = try fixture.objects("cases")
        #expect(cases.count == 54)
        for testCase in cases {
            let problem = try Self.knownProblem(with: testCase)
            try await withKnownIssue(problem) {
                try await makeCall(testCase)
            } when: {
                problem != nil
            }
        }
    }

    @MainActor
    private func makeCall(_ testCase: Fixture) async throws {
        let id = try testCase.string("id")
        let nativeCode = NativeCode(try testCase.optional("native_code", as: [String: Any].self).map(Fixture.init))
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: nativeCode.makeRegistry())
        let session = try await engine.openTab()
        let element = FyreSubtreeNode(id: 12, kind: .element, tagName: "PlayerView")
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [element])),
        ])

        host.emitCall(try testCase.object("call").call(id: 1, tabID: session.id))
        #expect(await waitUntil { !host.recordedCallResponses.isEmpty }, "\(id)")
        #expect(host.recordedCallResponses.map(\.callID) == [1], "\(id)")

        let expected = try testCase.object("expected")
        #expect(nativeCode.hasRun == (try expected.bool("native_code_runs")), "\(id)")
        let response = try expected.object("response")
        switch host.recordedCallResponses.first?.response {
        case .value(let json) where try response.int("tag") == 0:
            let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
            #expect(Self.isAnswer(value, to: response.fields["value"]), "\(id): \(json)")
        case .error(let error) where try response.int("tag") == 1:
            #expect(try error.name == response.errorName(), "\(id): \(error)")
        case .bytes(let data) where try response.int("tag") == 2:
            #expect(try data == response.bytes("data_hex"), "\(id)")
        case let other:
            Issue.record("\(id): \(String(describing: other))")
        }
        await engine.shutdown()
    }

    /// An answer can say more than the kit expects. The time of a position is that of the real clock.
    private static func isAnswer(_ value: Any, to expected: Any?) -> Bool {
        guard let value = value as? [String: Any], let expected = expected as? [String: Any] else {
            return (value as? NSObject) == (expected as? NSObject)
        }
        return expected.allSatisfy { name, expected in
            name == "timestamp" ? value[name] != nil : isAnswer(value[name] ?? NSNull(), to: expected)
        }
    }

    // MARK: - Capabilities

    @Test("The client names the capabilities as the kit does")
    func capabilityIDs() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json"))
        var ids = try fixture.strings("canonical_ids")
        withKnownIssue("A page cannot read or save files (#73)") {
            #expect(!ids.contains("fyre.files"))
        }
        ids.removeAll { $0 == "fyre.files" }
        #expect(ids == [
            FyreCapabilityID.clipboard,
            FyreCapabilityID.filePicker,
            FyreCapabilityID.share,
            FyreCapabilityID.haptics,
            FyreCapabilityID.geolocation,
            FyreCapabilityID.motion,
            FyreCapabilityID.notifications,
        ])
    }

    @Test("A page reads and saves files, and never learns where they are")
    func files() async throws {
        let calls = try Fixture(contentsOf: Self.fixtures("calls/page_calls.json"))
        let schemas = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json"))
        #expect(try calls.objects("file_reads").count == 7)
        #expect(try calls.objects("saved_names").count == 5)
        #expect(try schemas.objects("file_answers").count == 17)
        let file = try #require(URL(string: "https://fyre.dev/draft.pdf"))
        let answer = try await FyreEngine.dispatchCapability(FilePickerDouble(file: file), method: "pick", argumentJSON: "null")
        guard case .value(let json) = answer else { Issue.record("\(answer)"); return }
        let picked = Fixture(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:])
        let record = try #require(try picked.objects("files").first)
        let fields = try schemas.object("file_record").object("fields")
        let files = await FyreElementRegistry.standard().capability(for: "fyre.files")
        withKnownIssue("A page cannot read or save files, and gets their addresses (#73)") {
            #expect(Set(record.fields.keys) == Set(fields.fields.keys))
            #expect(files != nil)
        }
    }

    @Test("Capabilities refuse what the kit forbids")
    func capabilityRules() async throws {
        func answer(_ provider: any FyreCapabilityProvider, _ method: String, _ argument: String = "null") async throws -> Fixture {
            let answer = try await FyreEngine.dispatchCapability(provider, method: method, argumentJSON: argument)
            guard case .value(let json) = answer else { return Fixture([:]) }
            return Fixture(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:])
        }
        func error(_ provider: any FyreCapabilityProvider, _ method: String, _ argument: String = "null") async -> FyreCallError.Name? {
            await #expect(throws: FyreCallError.self) { _ = try await answer(provider, method, argument) }?.name
        }
        let schemas = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json")).object("capabilities")

        let coordinator = await FyreFilePickerCoordinator()
        let picker = FyreFilePickerProvider(coordinator: coordinator)
        for method in try schemas.object("fyre.filePicker").strings("forbidden_methods") {
            #expect(await error(picker, method) == .notFound, "\(method)")
        }
        await coordinator.cancelAll()
        #expect(try await answer(picker, "pick").bool("cancelled"))

        let share = FyreShareProvider(share: { _, _, _ in true })
        for scheme in try schemas.object("fyre.share").strings("url_forbidden_schemes") {
            #expect(await error(share, "share", #"{"url":"\#(scheme):alert(1)"}"#) == .data, "\(scheme)")
        }
        for scheme in try schemas.object("fyre.share").strings("url_allowed_schemes") {
            #expect(try await answer(share, "share", #"{"url":"\#(scheme)://fyre.dev"}"#).bool("shared"), "\(scheme)")
        }

        let haptics = FyreHapticsProvider(perform: { _ in })
        let trigger = try schemas.object("fyre.haptics").object("methods").object("trigger")
        for style in try trigger.strings("allowed_styles") {
            #expect(try await answer(haptics, "trigger", #"{"style":"\#(style)"}"#).bool("ok"), "\(style)")
        }

        let nowhere = FyreLocationProvider(requestPosition: {
            FyreGeolocationCoordinates(latitude: .nan, longitude: 0, accuracy: 5)
        })
        #expect(await error(nowhere, "getCurrentPosition") == .notReadable)
        let endless = FyreMotionProvider(sample: { FyreDeviceMotionSnapshot(accelerationX: .infinity, timestamp: 1) })
        #expect(await error(endless, "requestCurrentMotion") == .notReadable)

        let notifications = FyreNotificationProvider(client: NotificationCenterDouble())
        let post = try await answer(notifications, "post", #"{"id":"n1","title":"Hi","body":"World"}"#)
        #expect(try post.bool("delivered"))
        #expect(try post.string("id") == "n1")
    }
}

private struct FilePickerDouble: FyreFilePickerCapability {
    let capabilityID = FyreCapabilityID.filePicker
    let file: URL
    func pickFiles(accept: [String], multiple: Bool) async -> [URL] { [file] }
}

private struct NotificationCenterDouble: FyreNotificationCenterClient {
    var onRequest: @Sendable () -> Void = {}
    func requestAuthorization() async throws -> Bool { onRequest(); return true }
    func scheduleNotification(identifier: String, title: String, body: String) async throws { onRequest() }
}

/// The native functions and capabilities of the app in the kit. They do what a case says, and note that they have run.
private final class NativeCode: Sendable {
    private let run = Mutex(false)
    private let returnedJSON: String?
    private let returnedBytes: Data?
    private let refuses: Bool

    var hasRun: Bool { run.withLock { $0 } }

    init(_ fixture: Fixture?) {
        returnedJSON = (fixture?.fields["returns"]).flatMap {
            try? JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed)
        }.map { String(decoding: $0, as: UTF8.self) }
        returnedBytes = try? fixture?.bytes("returns_bytes")
        refuses = fixture?.has("refuses") == true
    }

    private var returned: Fixture {
        let object = returnedJSON.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        return Fixture(object ?? [:])
    }

    private func note() { run.withLock { $0 = true } }

    @MainActor
    func makeRegistry() -> FyreElementRegistry {
        struct Failure: Error {}

        let registry = FyreElementRegistry.standard()
        for name in ["deleteDraft", "pause", "thumbnail"] {
            registry.registerFunction(name) { [self] _, _, _ in
                note()
                if refuses { throw FyreCallError(.notAllowed, "The user has refused.") }
                if let returnedBytes { return .bytes(returnedBytes) }
                guard let returnedJSON else { throw Failure() }
                return .value(json: returnedJSON)
            }
        }
        registry.registerCapability(FyreClipboardProvider(
            read: { [self] in note(); return try? returned.optional("text") },
            write: { [self] _ in note(); return true }
        ))
        registry.registerCapability(FyreShareProvider(share: { [self] _, _, _ in note(); return true }))
        registry.registerCapability(FyreHapticsProvider(perform: { [self] _ in note() }))
        registry.registerCapability(FyreNotificationProvider(client: NotificationCenterDouble(onRequest: { [self] in note() })))
        registry.registerCapability(FyreLocationProvider(requestPosition: { [self] in
            note()
            guard let latitude = try? returned.double("latitude"), let longitude = try? returned.double("longitude") else {
                return nil
            }
            return FyreGeolocationCoordinates(latitude: latitude, longitude: longitude, accuracy: 12.5)
        }))
        registry.registerCapability(FyreMotionProvider(sample: { [self] in
            note()
            guard let acceleration = try? returned.object("acceleration"),
                  let rotation = try? returned.object("rotationRate") else { return nil }
            return FyreDeviceMotionSnapshot(
                accelerationX: (try? acceleration.double("x")) ?? 0,
                accelerationY: (try? acceleration.double("y")) ?? 0,
                accelerationZ: (try? acceleration.double("z")) ?? 0,
                rotationRateAlpha: (try? rotation.double("alpha")) ?? 0,
                rotationRateBeta: (try? rotation.double("beta")) ?? 0,
                rotationRateGamma: (try? rotation.double("gamma")) ?? 0,
                timestamp: 1
            )
        }))
        return registry
    }
}
