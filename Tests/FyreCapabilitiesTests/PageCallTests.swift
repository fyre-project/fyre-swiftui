import Foundation
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
@testable import FyreLocation
@testable import FyreNotifications
import FyreTestSupport

@Suite("Which calls of a page the app answers, and how", .oneAtATime)
@MainActor
struct PageCallTests {
    struct Call: CustomTestStringConvertible {
        var target: String
        var method = ""
        var argument = "null"
        var needsTap = false
        /// What the page hears if it may make the call.
        var answer: Answer

        var testDescription: String { "\(target) \(method) \(argument)" }
    }

    enum Answer: Equatable {
        case value(String)
        case error(FyreCallError.Name)

        init?(_ response: FyreCallResponse?) {
            switch response {
            case .value(let json): self = .value(json)
            case .error(let error): self = .error(error.name)
            case .bytes, nil: return nil
            }
        }
    }

    nonisolated static let calls = [
        Call(target: "fyre.clipboard", method: "read", needsTap: true, answer: .value(#"{"text":"Order 5"}"#)),
        Call(target: "fyre.clipboard", method: "write", argument: #"{"text":"Hi"}"#, needsTap: true, answer: .value(#"{"ok":true}"#)),
        Call(target: "fyre.clipboard", method: "write", argument: #"{"text":5}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.clipboard", method: "write", needsTap: true, answer: .error(.data)),
        // Only the names in client-spec 8.2 work. Another one could get around the tap.
        Call(target: "fyre.clipboard", method: "readText", answer: .error(.notFound)),
        Call(target: "fyre.haptics", method: "trigger", argument: #"{"style":"light"}"#, answer: .value(#"{"ok":true}"#)),
        Call(target: "fyre.haptics", method: "trigger", argument: #"{"style":"loud"}"#, answer: .error(.data)),
        Call(target: "fyre.share", method: "share", argument: #"{"url":"https://app.example/5"}"#, needsTap: true, answer: .value(#"{"cancelled":true,"shared":false}"#)),
        Call(target: "fyre.share", method: "share", argument: #"{"url":"../5"}"#, needsTap: true, answer: .value(#"{"cancelled":true,"shared":false}"#)),
        Call(target: "fyre.share", method: "share", argument: #"{"url":"file:///etc/passwd"}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.share", method: "share", argument: #"{"title":5}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.share", method: "share", needsTap: true, answer: .error(.data)),
        Call(target: "fyre.filePicker", method: "pick", argument: #"{"multiple":"yes"}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.filePicker", method: "pick", argument: #"{"source":"camera"}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.filePicker", method: "list", answer: .error(.notFound)),
        Call(target: "fyre.files", method: "read", argument: #"{"id":"x","offset":0,"length":5}"#, answer: .error(.notFound)),
        Call(target: "fyre.files", method: "read", argument: #"{"id":"x","offset":-1,"length":5}"#, answer: .error(.data)),
        Call(target: "fyre.files", method: "save", argument: #"{"name":"a.bin","base64":"%"}"#, needsTap: true, answer: .error(.data)),
        Call(target: "fyre.files", method: "list", answer: .error(.notFound)),
        Call(target: "fyre.geolocation", method: "getCurrentPosition", answer: .error(.notAllowed)),
        Call(target: "fyre.geolocation", method: "getCurrentPosition", argument: #"{"timeoutMs":"soon"}"#, answer: .error(.data)),
        Call(target: "fyre.notifications", method: "requestPermission", needsTap: true, answer: .value(#"{"status":"denied"}"#)),
        Call(target: "fyre.notifications", method: "post", argument: #"{"title":"Hi"}"#, answer: .error(.notAllowed)),
        Call(target: "fyre.notifications", method: "post", argument: #"{"body":"Hi"}"#, answer: .error(.data)),
        Call(target: "fyre.motion", method: "requestCurrentMotion", answer: .error(.notFound)),
    ]

    @Test("A page gets an answer if its site and its user allow the call, and a refusal otherwise", arguments: calls)
    func answers(call: Call) async throws {
        // An Apple TV has no files.
        let isMissing = call.target.hasPrefix("fyre.file") && !FyreFilePickerProvider().isAvailable
        let expected = isMissing ? .error(.notFound) : call.answer
        let (session, page) = try await openPage()
        for origin in ["https://app.example", "https://evil.example"] {
            for hasTapped in [true, false] {
                let isAllowed = origin == "https://app.example" && (hasTapped || !call.needsTap)
                FyreDiagnostics.resetDeduplication()
                var codes: [String] = []
                let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
                defer { FyreDiagnostics.removeObserver(observer) }

                let answer = await page.call(
                    call.target,
                    call.method,
                    call.argument,
                    origin: origin,
                    hasUserActivation: hasTapped
                )
                #expect(Answer(answer) == (isAllowed ? expected : .error(.notAllowed)), "\(origin), tapped: \(hasTapped)")
                #expect(codes.contains("FYRE-CALL-001") == !isAllowed, "\(origin), tapped: \(hasTapped)")
            }
        }
        await session.engine.shutdown()
    }

    @Test("The provider hears how accurate the position has to be, and how long the page waits", arguments: [
        ("{}", "false nil"),
        (#"{"enableHighAccuracy":true,"timeoutMs":2500}"#, "true 2.5 seconds"),
        // As in a browser, a time that is too long or too short counts as the longest or shortest that there is.
        (#"{"timeoutMs":-1}"#, "false 0.0 seconds"),
        (#"{"timeoutMs":1e300}"#, "false 4294967.295 seconds"),
    ])
    func locationOptions(argument: String, expected: String) async throws {
        struct Location: FyreGeolocationCapability {
            let capabilityID = FyreCapabilityID.geolocation
            func requestCurrentPosition(highAccuracy: Bool, timeout: Duration?) async throws -> FyreGeolocationCoordinates {
                throw FyreCallError(.notReadable, "\(highAccuracy) \(timeout?.description ?? "nil")")
            }
        }
        let (session, page) = try await openPage()
        session.engine.registry.registerCapability(Location())
        #expect(await page.call("fyre.geolocation", "getCurrentPosition", argument) == .error(FyreCallError(.notReadable, expected)))
        await session.engine.shutdown()
    }

    @Test("What could tell a page where the user is, such as a map, follows the same rule as a call")
    func offers() async throws {
        let (session, _) = try await openPage()
        let engine = session.engine
        func mayKnow(_ page: String) -> Bool { engine.offers(FyreCapabilityID.geolocation, to: URL(string: page)) }
        #expect(mayKnow("https://app.example/orders"))
        #expect(!mayKnow("https://evil.example/orders") && !mayKnow("about:blank") && !engine.offers(FyreCapabilityID.geolocation, to: nil))
        engine.registry.unregisterCapability(id: FyreCapabilityID.geolocation)
        #expect(!mayKnow("https://app.example/orders"))
        await engine.shutdown()
    }

    @Test("A notification that nobody gets to see is not delivered")
    func unseenNotification() async throws {
        struct Unseen: FyreNotificationCapability {
            let capabilityID = FyreCapabilityID.notifications
            func requestPermission() async throws -> FyreNotificationPermission { .granted }
            func post(id: String, title: String, body: String) async throws -> Bool { false }
        }
        let (session, page) = try await openPage()
        session.engine.registry.registerCapability(Unseen())
        #expect(await page.call("fyre.notifications", "post", #"{"id":"1","title":"Hi"}"#) == .value(json: #"{"delivered":false,"id":"1"}"#))
        await session.engine.shutdown()
    }

    /// The user of this app has refused notifications and the location, and shares nothing.
    private func openPage() async throws -> (FyreTabSession, CallingPage) {
        let registry = FyreElementRegistry.standard()
        registry.registerCapability(FyreClipboardProvider(read: { "Order 5" }, write: { _ in true }))
        registry.registerCapability(FyreHapticsProvider(perform: { _ in }))
        registry.registerCapability(FyreShareProvider(share: { _, _, _ in false }))
        registry.registerCapability(FyreLocationProvider(requestPosition: { throw FyreCallError(.notAllowed, "No.") }))
        registry.registerCapability(FyreNotificationProvider(client: Refusal()))
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: "<Text>Hello</Text>")
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.store.root != nil })
        return (session, CallingPage(host: host, tabID: session.id))
    }

    private struct Refusal: FyreNotificationCenterClient {
        func permission() async -> FyreNotificationPermission { .denied }
        func requestAuthorization() async throws {}
        func scheduleNotification(identifier: String, title: String, body: String) async throws -> Bool { true }
    }
}
