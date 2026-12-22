import AuthenticationServices
import SwiftUI

/// Modifier for the colors of a `<SignInWithAppleButton>`.
///
/// Usage:
/// ```html
/// <SignInWithAppleButton style="signInWithAppleButtonStyle(.whiteOutline)" />
/// ```
public enum SignInWithAppleButtonStyleModifier: @unchecked Sendable {
    case signInWithAppleButtonStyle(SignInWithAppleButton.Style)
}

extension SignInWithAppleButtonStyleModifier: RuntimeViewModifier {
    public static var baseName: String { "signInWithAppleButtonStyle" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "SignInWithAppleButtonStyleModifier")
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SignInWithAppleButtonStyleModifier", argument: "style")
        }
        guard let style = SignInWithAppleButton.Style(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SignInWithAppleButtonStyleModifier",
                argument: "style",
                reason: "expected .black, .white or .whiteOutline"
            )
        }
        self = .signInWithAppleButtonStyle(style)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .signInWithAppleButtonStyle(let style):
            _content.signInWithAppleButtonStyle(style)
        }
    }
}
