import SwiftUI

/// Says which element has the focus at first, in the area that `focusScope` has given the same name. With `prefersDefaultFocus(false, in: login)`, it
/// does not want it. An iPhone, iPad and Apple Vision Pro do not have it.
///
/// ```vml
/// <VStack style="focusScope(login)">
///     <TextField name="username" />
///     <SecureField name="password" style="prefersDefaultFocus(in: login)" />
/// </VStack>
/// ```
#if os(macOS) || os(tvOS) || os(watchOS)
enum PrefersDefaultFocusModifier: @unchecked Sendable {
    case prefersDefaultFocus(Bool, in: String)
}

extension PrefersDefaultFocusModifier: RuntimeViewModifier {
    static var baseName: String { "prefersDefaultFocus" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["in"],
            maxUnlabeled: 1,
            modifier: "PrefersDefaultFocusModifier"
        )
        let prefersDefault: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "prefersDefault",
            default: true,
            modifier: "PrefersDefaultFocusModifier"
        )

        // Parse the scope identifier from the "in:" parameter
        guard let inArg = syntax.argument(named: "in") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PrefersDefaultFocusModifier", argument: "in")
        }
        if let scopeId = inArg.expression.identifierName ?? String(syntax: inArg.expression),
           !scopeId.isEmpty {
            self = .prefersDefaultFocus(prefersDefault, in: scopeId)
            return
        }

        throw ModifierParseError.invalidArgumentValue(
            modifier: "PrefersDefaultFocusModifier",
            argument: "in",
            reason: "expected a scope identifier or non-empty string literal"
        )
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .prefersDefaultFocus(let prefers, let scopeId):
            PrefersDefaultFocusBody(prefers: prefers, scopeId: scopeId, content: _content)
        }
    }
}

private struct PrefersDefaultFocusBody<Content: View>: View {
    let prefers: Bool
    let scopeId: String
    let content: Content

    @Environment(\.focusNamespaces) private var focusNamespaces

    var body: some View {
        if let namespace = focusNamespaces.namespace(for: scopeId) {
            content.prefersDefaultFocus(prefers, in: namespace)
        } else {
            // Scope not found, just return content
            content
        }
    }
}
#endif
