#if os(macOS)
import AuthenticationServices
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Clicks `<SignInWithAppleButton>` on a page. An ordinary button stands in for Apple's, and answers at once.
@MainActor
@Suite("Sign in with Apple", .oneAtATime)
struct SignInWithAppleTests {
    private struct Credential: AppleIDCredential {
        var authorizationCode: Data? = Data("the-code".utf8)
        var identityToken: Data? = Data("the-token".utf8)
        var state: String?
        var fullName: PersonNameComponents? = PersonNameComponents()
        var email: String?
    }

    @Test("The first time, the page gets what Apple's JavaScript library would tell it")
    func firstTime() async throws {
        let ada = PersonNameComponents(givenName: "Ada", familyName: "Lovelace")
        let event = try await event(
            after: .success(Credential(state: "the-state", fullName: ada, email: "ada@example.com")),
            attributes: ["requestedScopes": "[.fullName, .email]", "nonce": "the-nonce", "state": "the-state"]
        ) { request in
            #expect(request.requestedScopes == [.fullName, .email])
            #expect(request.nonce == "the-nonce")
            #expect(request.state == "the-state")
        }
        #expect(event == Event("success", """
        {"authorization":{"code":"the-code","id_token":"the-token","state":"the-state"},\
        "user":{"email":"ada@example.com","name":{"firstName":"Ada","lastName":"Lovelace"}}}
        """))
    }

    @Test("After that, Apple no longer tells who the user is")
    func laterTimes() async throws {
        let event = try await event(after: .success(Credential())) { request in
            #expect(request.requestedScopes == nil)
            #expect(request.nonce == nil)
            #expect(request.state == nil)
        }
        #expect(event == Event("success", #"{"authorization":{"code":"the-code","id_token":"the-token"}}"#))
    }

    @Test("A page can ask for one scope", arguments: [".email", "email", "[.email]"])
    func oneScope(attribute: String) async throws {
        _ = try await event(after: .success(Credential()), attributes: ["requestedScopes": attribute]) { request in
            #expect(request.requestedScopes == [.email])
        }
    }

    @Test("When it does not work, the page gets the reason", arguments: [
        (ASAuthorizationError(.canceled) as any Error, "user_cancelled_authorize"),
        (ASAuthorizationError(.failed), "failed"),
        (ASAuthorizationError(.invalidResponse), "invalidResponse"),
        (ASAuthorizationError(.notHandled), "notHandled"),
        (ASAuthorizationError(.unknown), "unknown"),
        (CancellationError(), "unknown"),
    ])
    func failure(error: any Error, name: String) async throws {
        #expect(try await event(after: .failure(error)) == Event("failure", #"{"error":"\#(name)"}"#))
    }

    @Test("A value that can't be read is reported with what is allowed")
    func warnings() async throws {
        var warnings: [String] = []
        let token = FyreDiagnostics.addObserver { warnings.append("\($0.code) \($0.message)") }
        defer { FyreDiagnostics.removeObserver(token) }
        _ = try await event(after: .success(Credential()), attributes: ["type": "login", "requestedScopes": "[.name]"])
        #expect(await waitUntil { warnings.count == 2 })
        #expect(warnings.sorted() == [
            #"FYRE-ATTR-001 Ignored invalid attribute requestedScopes="[.name]" (expected [.fullName, .email])."#,
            #"FYRE-ATTR-001 Ignored invalid attribute type="login" (expected signIn, signUp or continue)."#,
        ])
    }

    // MARK: -

    private struct Event: Equatable {
        let name: String
        let detail: String?

        init(_ name: String, _ detail: String?) {
            self.name = name
            self.detail = detail
        }
    }

    /// The only event that a click sends, with the keys of its JSON in alphabetical order.
    private func event(
        after result: Result<any AppleIDCredential, any Error>,
        attributes: [String: String] = [:],
        check: @escaping (ASAuthorizationAppleIDRequest) -> Void = { _ in }
    ) async throws -> Event? {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "SignInWithAppleButton", attributes: attributes),
            ])),
        ])
        let appleSignIn = AppleSignIn { _, onRequest, onCompletion in
            AnyView(SwiftUI.Button("Sign in") {
                let request = ASAuthorizationAppleIDProvider().createRequest()
                onRequest(request)
                check(request)
                onCompletion(result)
            })
        }
        let window = HostedWindow(
            FyreView(session: session).environment(\.appleSignIn, appleSignIn),
            // High enough that the diagnostics at the bottom do not cover the button.
            size: CGSize(width: 200, height: 400)
        )
        #expect(await window.click(2, in: session))
        // Events arrive in the order they were sent, so this one comes after all others.
        session.dispatchCustomEvent(2, name: "last", detail: [:])
        let events = {
            host.recordedInputs.compactMap { input -> Event? in
                guard case let .customEvent(2, name, detail, _) = input.event else { return nil }
                return Event(name, detail)
            }
        }
        #expect(await waitUntil { events().last?.name == "last" })
        let sent = events().dropLast()
        #expect(sent.count == 1)
        window.close()
        await engine.shutdown()

        guard let event = sent.first, let detail = event.detail else { return sent.first }
        let object = try JSONSerialization.jsonObject(with: Data(detail.utf8))
        let sorted = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        return Event(event.name, String(decoding: sorted, as: UTF8.self))
    }
}
#endif
