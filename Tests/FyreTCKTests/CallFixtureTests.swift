import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreMotion
@testable import FyreNotifications
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Calls From a Page

    @Test("Each call from a page gets the one answer that the kit expects")
    @MainActor
    func pageCalls() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("calls/page_calls.json"))
        #expect(try Set(fixture.object("error_names").fields.keys) == Set(FyreCallError.Name.allCases.map(\.rawValue)))

        let cases = try fixture.objects("cases")
        #expect(cases.count == 54)
        for testCase in cases {
            // An Apple TV has no files.
            let needsFiles = try testCase.object("call").string("target").hasPrefix("fyre.file")
            guard FyreFilePickerProvider().isAvailable || !needsFiles else { continue }
            try await makeCall(testCase)
        }
    }

    @MainActor
    private func makeCall(_ testCase: Fixture) async throws {
        let id = try testCase.string("id")
        let nativeCode = try NativeCode(testCase.optional("native_code", as: [String: Any].self).map(Fixture.init))
        defer { nativeCode.removeFiles() }
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: nativeCode.makeRegistry())
        engine.additionalSites = ["https://shop.example:8443"]
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let element = FyreSubtreeNode(id: 12, kind: .element, tagName: "PlayerView")
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [element])),
        ])

        FyreDiagnostics.resetDeduplication()
        var diagnostics: [String] = []
        let observer = FyreDiagnostics.addObserver { diagnostics.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        #expect(await waitUntil { session.store.root != nil }, "\(id)")
        session.pageFiles["k3v9x1"] = try nativeCode.takeFileOfPage()
        let call = try testCase.object("call").call(id: 1, tabID: session.id)
        host.emitCall(call)
        let hasAnswer = await waitUntil {
            if let dialog = engine.filePickerCoordinator.activeRequest {
                engine.filePickerCoordinator.completeRequest(id: dialog.id, with: .success(nativeCode.answerOfUser()))
            }
            return !host.recordedCallResponses.isEmpty
        }
        #expect(hasAnswer, "\(id)")
        #expect(host.recordedCallResponses.map(\.callID) == [1], "\(id)")

        let expected = try testCase.object("expected")
        #expect(try diagnostics == [expected.optional("diagnostic")].compactMap(\.self), "\(id)")
        // The client reads a file by itself.
        if call.method != "read" || call.target != FyreCapabilityID.files {
            #expect(nativeCode.hasRun == (try expected.bool("native_code_runs")), "\(id)")
        }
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

    /// An answer can say more than the kit expects. The time of a position is that of the real clock, and the client
    /// makes up the ID of a file.
    private static func isAnswer(_ value: Any, to expected: Any?) -> Bool {
        if let files = value as? [[String: Any]], let expected = expected as? [[String: Any]] {
            return files.count == expected.count && zip(files, expected).allSatisfy { file, expected in
                file.filter { $0.key != "id" } as NSDictionary == expected.filter { $0.key != "id" } as NSDictionary
                    && UUID(uuidString: file["id"] as? String ?? "") != nil
            }
        }
        guard let value = value as? [String: Any], let expected = expected as? [String: Any] else {
            return (value as? NSObject) == (expected as? NSObject)
        }
        return expected.allSatisfy { name, expected in
            name == "timestamp" ? value[name] != nil : isAnswer(value[name] ?? NSNull(), to: expected)
        }
    }

    // MARK: - Requests That Nobody Waits For

    #if !os(tvOS)
    // The calls in it ask for files.
    @Test("The client closes a dialog and stops a call that the engine has cancelled, and sends no answer")
    @MainActor
    func cancelledRequests() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("calls/cancelled_requests.json")).objects("scenarios")
        #expect(scenarios.count == 8)
        for scenario in scenarios {
            let host = ProgrammaticMockHost()
            let location = SlowLocation()
            let registry = FyreElementRegistry.standard()
            registry.registerCapability(FyreLocationProvider(requestPosition: location.position))
            let engine = FyreEngine(host: host, registry: registry)
            let session = try await engine.openTab(url: URL(string: "https://app.example/"))
            session.dialogPromotionDelay = .zero
            let picker = engine.filePickerCoordinator
            let page = FyreSubtreeNode(id: 1, kind: .element, tagName: "body")
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: page)])
            #expect(await waitUntil { session.hasRenderedBody })
            /// The call for the file picker, and the one for the location.
            var pick: UInt64?, locate: UInt64?
            func openCalls() -> [UInt64] {
                [picker.activeRequest == nil ? nil : pick, location.isSearching ? locate : nil].compactMap(\.self)
            }
            var answers = 0
            for (index, step) in try scenario.objects("steps").enumerated() {
                let place: Comment = "\(try scenario.string("id")), step \(index + 1)"
                if step.has("receives") {
                    let event = try step.object("receives")
                    switch try event.int("event_kind") {
                    case 1:
                        let isCopy = try event.bool("is_copy_of_the_same_page")
                        host.emitOps(tabID: session.id, ops: [.resetDocument(root: isCopy ? page : FyreSubtreeNode(
                            id: 2, kind: .element, tagName: "body"
                        ))])
                    case 3:
                        host.emitDialog(FyreDialogRequest(
                            id: try event.number("id"), tabID: session.id, kind: .confirm(message: "Sure?")
                        ))
                    case 9:
                        let call = FyreCall(
                            id: try event.number("id"), tabID: session.id, origin: "https://app.example",
                            url: URL(string: "https://app.example/")!, hasUserActivation: true,
                            target: try event.string("target"), method: try event.string("method"), argumentJSON: "{}"
                        )
                        if call.target == FyreCapabilityID.filePicker { pick = call.id } else { locate = call.id }
                        host.emitCall(call)
                    case let kind:
                        #expect(kind == 11, place)
                        var encoder = CraneWireEncoder()
                        encoder.writeCancelledRequest(FyreCancelledRequest(
                            tabID: session.id,
                            kind: try event.string("kind") == "call" ? .call : .dialog,
                            id: try event.number("id")
                        ))
                        host.emitEvent(kind: UInt32(kind), tabID: session.id, payload: Data(encoder.bytes))
                    }
                } else if step.has("work_finishes_for_call") {
                    if try step.number("work_finishes_for_call") == locate { location.find() }
                    if let request = picker.activeRequest { picker.completeRequest(id: request.id, with: .success(.cancelled)) }
                } else {
                    #expect(try step.bool("user_answers_the_dialog"), place)
                    session.respondToDialog(.accepted(text: nil))
                }

                let expected = try step.object("expected")
                let dialog = try expected.optional("dialog_shown", as: NSNumber.self)?.uint64Value
                let calls = try expected.get("open_calls", as: [NSNumber].self).map(\.uint64Value)
                #expect(await waitUntil { session.activeDialog?.id == dialog && openCalls() == calls }, place)
                // An answer leaves the client before this event does.
                let events = host.recordedInputs.count
                session.dispatchCustomEvent(1, name: "last")
                #expect(await waitUntil { host.recordedInputs.count > events }, place)
                answers += expected.has("sends") ? 1 : 0
                #expect(await waitUntil {
                    host.recordedDialogResponses.count + host.recordedCallResponses.count == answers
                }, place)
                if expected.has("sends") {
                    let sent = try expected.object("sends")
                    let isCall = try sent.string("kind") == "call"
                    let id = isCall ? host.recordedCallResponses.last?.callID : host.recordedDialogResponses.last?.requestID
                    #expect(try id == sent.number("id"), place)
                    if isCall, step.has("receives") {
                        // The client has closed the file picker, as if the user had cancelled it.
                        let answer = FyreCallResponse.value(json: #"{"cancelled":true,"files":[]}"#)
                        #expect(host.recordedCallResponses.last?.response == answer, place)
                    }
                }
            }
            await engine.shutdown()
        }
    }
    #endif

    // MARK: - Capabilities

    @Test("The client names the capabilities as the kit does")
    func capabilityIDs() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json"))
        #expect(try fixture.strings("canonical_ids") == [
            FyreCapabilityID.clipboard,
            FyreCapabilityID.filePicker,
            FyreCapabilityID.files,
            FyreCapabilityID.share,
            FyreCapabilityID.haptics,
            FyreCapabilityID.geolocation,
            FyreCapabilityID.motion,
            FyreCapabilityID.notifications,
        ])
    }

    @Test("A page reads and saves files, and never learns where they are")
    @MainActor
    func files() async throws {
        let calls = try Fixture(contentsOf: Self.fixtures("calls/page_calls.json"))
        let schemas = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-tck-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let reads = try calls.objects("file_reads")
        #expect(reads.count == 7)
        for read in reads {
            let address = folder.appending(path: "draft.pdf")
            try Data(count: read.int("size")).write(to: address)
            for file in [try #require(try FyreUserFile(address)), try FyreUserFile(copyOf: address)] {
                let part = try await file.read(offset: read.int("offset"), length: read.int("length"))
                #expect(try part.count == read.int("returned_bytes"), "\(read.fields)")
            }
        }

        let names = try calls.objects("saved_names")
        #expect(names.count == 5)
        for name in names {
            #expect(try FyreFileName(name.string("name"), mimeType: nil, in: .current).text == name.string("used_name"))
        }

        let answers = try schemas.objects("file_answers")
        #expect(answers.count == 17)
        let fields = try Set(schemas.object("file_record").object("fields").fields.keys)
        for answer in answers {
            // What the client says about a file with this name, which can be a whole path.
            for expected in try answer.object("answer").objects("files") {
                let path = folder.appending(path: try expected.string("name"))
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: path)
                let record = FyrePageFiles().add(try #require(try FyreUserFile(path)))
                let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))
                let sent = Fixture(try #require(encoded as? [String: Any]))
                #expect(Set(sent.fields.keys) == fields)
                #expect(try !sent.string("name").contains(/[\/\\]/) && !sent.string("id").contains("/"))
                if try answer.bool("valid") { #expect(try sent.string("name") == expected.string("name")) }
            }
        }
    }

    @Test("Capabilities refuse what the kit forbids")
    @MainActor
    func capabilityRules() async throws {
        func answer(_ provider: any FyreCapabilityProvider, _ method: String, _ argument: String = "{}") async throws -> Fixture {
            let answer = try await FyreEngine.dispatchCapability(provider, method: method, argumentJSON: argument)
            guard case .value(let json) = answer else { return Fixture([:]) }
            return Fixture(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:])
        }
        func error(_ provider: any FyreCapabilityProvider, _ method: String, _ argument: String = "{}") async -> FyreCallError.Name? {
            await #expect(throws: FyreCallError.self) { _ = try await answer(provider, method, argument) }?.name
        }
        let schemas = try Fixture(contentsOf: Self.fixtures("capabilities/schemas.json")).object("capabilities")

        let host = LocalVMLMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        let page = CallingPage(host: host, tabID: session.id)
        for method in try schemas.object("fyre.filePicker").strings("forbidden_methods") {
            guard case .error(let error) = await page.call("fyre.filePicker", method) else {
                Issue.record("\(method) has worked")
                continue
            }
            #expect(error.name == .notFound, "\(method)")
        }
        await engine.shutdown()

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

/// Finds the position only when the test wants it.
private final class SlowLocation: Sendable {
    private let found = AsyncStream<Void>.makeStream()
    private let searches = Atomic(0)

    var isSearching: Bool { searches.load(ordering: .relaxed) > 0 }

    func find() { found.continuation.yield() }

    @Sendable
    func position() async -> FyreGeolocationCoordinates {
        searches.add(1, ordering: .relaxed)
        defer { searches.subtract(1, ordering: .relaxed) }
        for await _ in found.stream { break }
        return FyreGeolocationCoordinates(latitude: 52.5, longitude: 13.4, accuracy: 12.5)
    }
}

private struct NotificationCenterDouble: FyreNotificationCenterClient {
    var onRequest: @Sendable () -> Void = {}
    func permission() async -> FyreNotificationPermission { .granted }
    func requestAuthorization() async throws { onRequest() }
    func scheduleNotification(identifier: String, title: String, body: String) async throws -> Bool { onRequest(); return true }
}

/// The native functions and capabilities of the app in the kit, and its user. They do what a case says, and note that
/// they have run.
private final class NativeCode: Sendable {
    private let run = Mutex(false)
    private let returnedJSON: Data?
    private let returnedBytes: Data?
    private let refuses: Bool
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fyre-tck-\(UUID())")
    /// Whether the page already has a file.
    private let hasFile: Bool

    var hasRun: Bool { run.withLock { $0 } }

    init(_ fixture: Fixture?) throws {
        returnedJSON = (fixture?.fields["returns"]).flatMap {
            try? JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed)
        }
        returnedBytes = try? fixture?.bytes("returns_bytes")
        refuses = fixture?.has("refuses") == true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        hasFile = fixture?.has("does_not_know_the_file") != true
    }

    /// The file that the page already has. It can be gone since the user has chosen it.
    func takeFileOfPage() throws -> FyreUserFile? {
        guard hasFile else { return nil }
        let address = folder.appending(path: "draft.pdf")
        try (returnedBytes ?? Data()).write(to: address)
        defer { if returnedBytes == nil { try? FileManager.default.removeItem(at: address) } }
        return try FyreUserFile(address)
    }

    /// What the user does in a dialog.
    func answerOfUser() -> FyreFilePickerRequest.Answer {
        note()
        if (try? returned.bool("saved")) == false { return .cancelled }
        let files = (try? returned.objects("files")) ?? []
        return .files(files.compactMap { file in
            guard let name = try? file.string("name"), let size = try? file.int("size") else { return nil }
            let address = folder.appending(path: name)
            try? Data(count: size).write(to: address)
            return address
        })
    }

    func removeFiles() { try? FileManager.default.removeItem(at: folder) }

    private var returned: Fixture {
        let object = returnedJSON.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return Fixture(object ?? [:])
    }

    private func note() { run.withLock { $0 = true } }

    /// The user or the system refuses, or there is no value.
    private func fail() throws -> Never {
        throw refuses ? FyreCallError(.notAllowed, "The user has refused.") : FyreCallError(.notReadable, "No value.")
    }

    @MainActor
    func makeRegistry() -> FyreElementRegistry {
        struct Failure: Error {}

        let registry = FyreElementRegistry.standard()
        for name in ["deleteDraft", "pause", "thumbnail"] {
            if let returnedBytes {
                registry.registerFunction(name) { [self] _ in note(); return returnedBytes }
            } else {
                registry.registerFunction(name) { [self] _ in
                    note()
                    if refuses { try fail() }
                    guard let returnedJSON else { throw Failure() }
                    return try JSONDecoder().decode([String: Bool]?.self, from: returnedJSON)
                }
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
                try fail()
            }
            return FyreGeolocationCoordinates(latitude: latitude, longitude: longitude, accuracy: 12.5)
        }))
        registry.registerCapability(FyreMotionProvider(sample: { [self] in
            note()
            guard let acceleration = try? returned.object("acceleration"),
                  let rotation = try? returned.object("rotationRate") else { try fail() }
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
