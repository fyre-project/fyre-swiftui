//
//  SignInWithAppleButton.swift
//  FyreSwiftUI
//

import AuthenticationServices
import SwiftUI

/// Lets the user sign in with Apple. The app needs the entitlement "Sign in with Apple".
///
/// - `type`: `signIn` (without it), `signUp` or `continue`
/// - `requestedScopes`: `fullName,email`, or one of them
/// - `nonce`: text that comes back inside of the `id_token`
/// - `state`: text that comes back as `authorization.state`
///
/// When the user has decided, it sends one event, like Apple's JavaScript library:
/// - `success`: `{"authorization": {"code", "id_token", "state"}, "user": {"name": {"firstName", "lastName"}, "email"}}`.
///   Apple tells who the user is only the first time, and only what the user agreed to.
/// - `failure`: `{"error"}`, which is `user_cancelled_authorize`, `failed`, `invalidResponse`, `notHandled` or `unknown`
///
/// All of this is private, so none of it may get into a log.
struct SignInWithAppleButtonView: View {
    let node: FyreNode

    @Environment(\.appleSignIn) private var appleSignIn
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    var body: some View {
        let scopes = requestedScopes
        appleSignIn.makeButton(
            label ?? .signIn,
            { request in
                activeSession?.finishTyping(before: node.id)
                request.requestedScopes = scopes
                request.nonce = node.attributeValue(for: "nonce")
                request.state = node.attributeValue(for: "state")
            },
            { result in
                switch result {
                case .success(let credential): send("success", Self.detail(of: credential))
                case .failure(let error): send("failure", ["error": Self.name(of: error)])
                }
            }
        )
    }

    private var label: SignInWithAppleButton.Label? {
        node.words(for: "type", SignInLabelParseStrategy(), session: activeSession)
    }

    private var requestedScopes: [ASAuthorization.Scope]? {
        node.attributeValue(for: "requestedScopes", expected: "fullName, email, or both with a comma", session: activeSession) {
            let names = $0.words
            let scopes = names.compactMap { ["fullName": ASAuthorization.Scope.fullName, "email": .email][$0] }
            return scopes.count == names.count ? scopes : nil
        }
    }

    private func send(_ name: String, _ detail: [String: Any]) {
        FyreControlHelpers.dispatchCustomEvent(
            node,
            name: name,
            detail: detail,
            isFromUser: false,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    private static func detail(of credential: any AppleIDCredential) -> [String: Any] {
        var authorization: [String: String] = [:]
        authorization["code"] = credential.authorizationCode.map { String(decoding: $0, as: UTF8.self) }
        authorization["id_token"] = credential.identityToken.map { String(decoding: $0, as: UTF8.self) }
        authorization["state"] = credential.state

        var name: [String: String] = [:]
        name["firstName"] = credential.fullName?.givenName
        name["lastName"] = credential.fullName?.familyName
        var user: [String: Any] = [:]
        user["name"] = name.isEmpty ? nil : name
        user["email"] = credential.email

        return user.isEmpty ? ["authorization": authorization] : ["authorization": authorization, "user": user]
    }

    private static func name(of error: any Error) -> String {
        switch (error as? ASAuthorizationError)?.code {
        case .canceled: "user_cancelled_authorize"
        case .failed: "failed"
        case .invalidResponse: "invalidResponse"
        case .notHandled: "notHandled"
        default: "unknown"
        }
    }
}

/// What Apple says about the user. Only the system can make an `ASAuthorizationAppleIDCredential`, so tests have their own.
protocol AppleIDCredential {
    var authorizationCode: Data? { get }
    var identityToken: Data? { get }
    var state: String? { get }
    var fullName: PersonNameComponents? { get }
    var email: String? { get }
}

extension ASAuthorizationAppleIDCredential: AppleIDCredential {}

/// Makes the button that talks to the system. Tests replace it.
struct AppleSignIn: Sendable {
    var makeButton: @MainActor @Sendable (
        _ label: SignInWithAppleButton.Label,
        _ onRequest: @escaping (ASAuthorizationAppleIDRequest) -> Void,
        _ onCompletion: @escaping (Result<any AppleIDCredential, any Error>) -> Void
    ) -> AnyView = { label, onRequest, onCompletion in
        AnyView(SignInWithAppleButton(label, onRequest: onRequest) { result in
            onCompletion(Result {
                guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential else {
                    throw ASAuthorizationError(.invalidResponse)
                }
                return credential
            })
        })
    }
}

extension EnvironmentValues {
    @Entry var appleSignIn = AppleSignIn()
}

struct SignInLabelParseStrategy: PlainWords {
    static let expected = "signIn, signUp or continue"

    func parse(_ value: String) throws -> SignInWithAppleButton.Label {
        switch value.word {
        case "signIn": .signIn
        case "signUp": .signUp
        case "continue": .continue
        default: throw PlainWordsError.unknown
        }
    }
}
