import SwiftUI

/// Says what the keyboard on the screen writes in capital letters: `.never`, `.words`, `.sentences` or `.characters`.
///
/// ```vml
/// <TextField name="city" style="textInputAutocapitalization(.words)" />
/// ```
#if !os(macOS)
enum TextInputAutocapitalizationModifier: @unchecked Sendable {
    case textInputAutocapitalization(TextInputAutocapitalization?)
}

extension TextInputAutocapitalizationModifier: RuntimeViewModifier {
    static var baseName: String { "textInputAutocapitalization" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TextInputAutocapitalizationModifier"
        )
        let value: TextInputAutocapitalization? = try syntax.parseOptionalUnlabeledArgument(
            at: 0,
            name: "autocapitalization",
            modifier: "TextInputAutocapitalizationModifier"
        )
        self = .textInputAutocapitalization(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .textInputAutocapitalization(let value):
            _content.textInputAutocapitalization(value).fyreStyled(.capitalization)
        }
    }
}

extension TextInputAutocapitalization: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "TextInputAutocapitalization") else {
            return nil
        }

        switch name {
        case "never":
            self = .never
        case "words":
            self = .words
        case "sentences":
            self = .sentences
        case "characters":
            self = .characters
        default:
            return nil
        }
    }
}
#endif
