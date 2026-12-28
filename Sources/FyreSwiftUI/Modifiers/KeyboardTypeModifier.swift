import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Chooses the keyboard on the screen: `.default`, `.asciiCapable`, `.numbersAndPunctuation`, `.URL`, `.numberPad`, `.phonePad`, `.namePhonePad`,
/// `.emailAddress`, `.decimalPad`, `.twitter`, `.webSearch` or `.asciiCapableNumberPad`.
///
/// ```vml
/// <TextField name="email" style="keyboardType(.emailAddress)" />
/// ```
#if os(iOS) || os(tvOS) || os(visionOS)
enum KeyboardTypeModifier: @unchecked Sendable {
    case keyboardType(UIKeyboardType)
}

extension KeyboardTypeModifier: RuntimeViewModifier {
    static var baseName: String { "keyboardType" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "KeyboardTypeModifier")
        guard let value = syntax.unlabeledArgument(at: 0)
            .flatMap({ UIKeyboardType(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "KeyboardTypeModifier", argument: "type")
        }
        self = .keyboardType(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .keyboardType(let value):
            _content.keyboardType(value).fyreStyled(.keyboard)
        }
    }
}

extension UIKeyboardType: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "UIKeyboardType") else { return nil }

        switch name {
        case "default":
            self = .default
        case "asciiCapable":
            self = .asciiCapable
        case "numbersAndPunctuation":
            self = .numbersAndPunctuation
        case "URL":
            self = .URL
        case "numberPad":
            self = .numberPad
        case "phonePad":
            self = .phonePad
        case "namePhonePad":
            self = .namePhonePad
        case "emailAddress":
            self = .emailAddress
        case "decimalPad":
            self = .decimalPad
        case "twitter":
            self = .twitter
        case "webSearch":
            self = .webSearch
        case "asciiCapableNumberPad":
            self = .asciiCapableNumberPad
        default:
            return nil
        }
    }
}
#endif
