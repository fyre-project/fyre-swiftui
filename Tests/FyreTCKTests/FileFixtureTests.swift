#if !os(tvOS)
import Foundation
import Synchronization
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Files From a Server

    private static func files() throws -> Fixture { try Fixture(contentsOf: fixtures("navigation/files.json")) }

    @Test("The user sees the names that the kit expects")
    func shownNames() throws {
        let names = try Self.files().objects("shown_names")
        #expect(names.count == 6)
        for name in names {
            let shown = try FyreFileName(name.string("name"), mimeType: name.string("type"), in: .current)
            #expect(try shown.text == name.string("shown_name"))
        }
    }

    @Test("A script cannot deceive the user with a name either")
    func namesFromScripts() throws {
        var count = 0
        // In the others, the engine takes the name from the address.
        for testCase in try Self.files().objects("name_cases") where try testCase.string("url").hasSuffix("/report") {
            guard let name = try Self.name(in: testCase.string("content_disposition")) else { continue }
            count += 1
            let id: Comment = "\(try testCase.string("id"))"
            #expect(try FyreFileName.clean(name) == testCase.string("name"), id)
        }
        #expect(count == 11)
    }

    /// The name in a header, if it stands there as a script would write it.
    private static func name(in header: String) -> String? {
        if let match = header.wholeMatch(of: /attachment; filename="([^"\\%]*)"/) { return String(match.1) }
        return header.wholeMatch(of: /attachment; filename\*=UTF-8''([^;]*)/).flatMap { String($0.1).removingPercentEncoding }
    }

    @Test("The client shows a page, an error or a file, as the kit expects for each answer")
    @MainActor
    func answers() async throws {
        let cases = try Self.files().objects("answer_cases")
        #expect(cases.count == 49)
        for testCase in cases {
            let id: Comment = "\(try testCase.string("id"))"
            let address = try testCase.url("url")
            let answer = try testCase.answer()
            let host = LocalVMLMockHost()
            host.registerRoute("/", vml: "<Text>Home</Text>")
            host.registerDynamicRoute(address.path) { _ in answer }
            let engine = FyreEngine(host: host)
            let session = try await engine.openTab(url: URL(string: "https://app.example/"))
            #expect(await waitUntil { session.store.root != nil })
            let page = try #require(session.store.root)

            session.navigate(to: address)
            await settle(session, on: host)
            let expected = try testCase.object("expected")
            let result = try expected.string("result")
            #expect((session.store.root !== page) == (result == "shows_the_page"), id)
            #expect((session.lastNavigationFailure != nil) == (result == "fails"), id)
            #expect(session.serverFiles.count == (result == "is_a_file" ? 1 : 0), id)
            if result == "fails" {
                #expect(try session.lastNavigationFailure?.statusCode == expected.object("failure").int("status_code"), id)
            }
            if result == "is_a_file" {
                let file = try #require(session.serverFiles.first, id)
                let offer = try expected.object("file")
                #expect(try file.offer.name == offer.string("name"), id)
                #expect(try file.offer.mimeType == offer.string("type"), id)
                #expect(try file.offer.size == offer.optional("size", as: NSNumber.self)?.uint64Value, id)
                #expect(try file.offer.isAttachment == offer.bool("is_attachment"), id)
                #expect(file.offer.hasUserActivation && file.offer.url == address, id)
                #expect(await waitUntil { file.state != .loading }, id)
                #expect(try file.place.map { try Data(contentsOf: $0) } == answer.body, id)
            }
            await engine.shutdown()
        }
    }

    /// Waits until the engine has done all that the client has asked for, and the client has heard of it.
    @MainActor
    private func settle(_ session: FyreTabSession, on host: LocalVMLMockHost) async {
        let isDone = Atomic(false)
        host.onInput { _, _, event in
            if case .customEvent(_, "settled", _, _) = event { isDone.store(true, ordering: .relaxed) }
        }
        guard let root = session.store.root else { return }
        session.dispatchCustomEvent(root.id, name: "settled")
        #expect(await waitUntil { isDone.load(ordering: .relaxed) })
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { session.debugDiagnostics.contains { $0.message.contains("settled") } })
    }
}

private extension Fixture {
    func answer() throws -> FyreRouteResponse {
        var headers = try get("headers", as: [String: String].self)
        return FyreRouteResponse(
            status: try int("status"),
            contentType: headers.removeValue(forKey: "Content-Type") ?? "",
            location: headers.removeValue(forKey: "Location"),
            headers: headers,
            body: try has("body_hex") ? bytes("body_hex") : Data(string("body").utf8)
        )
    }
}
#endif
