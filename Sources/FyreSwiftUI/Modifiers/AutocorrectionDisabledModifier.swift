import SwiftUI

/// Modifier for disabling autocorrection on text fields.
///
/// Usage:
/// ```html
/// <textfield modifiers="autocorrectionDisabled()">
/// <textfield modifiers="autocorrectionDisabled(true)">
/// <textfield modifiers="autocorrectionDisabled(false)">
/// ```
enum AutocorrectionDisabledModifier: @unchecked Sendable {
    case autocorrectionDisabled(Bool)
}

extension AutocorrectionDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "autocorrectionDisabled" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AutocorrectionDisabledModifier")
        let value: Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "disable", default: true, modifier: "AutocorrectionDisabledModifier")
        self = .autocorrectionDisabled(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .autocorrectionDisabled(let value):
            _content.autocorrectionDisabled(value).fyreStyled(.autocorrection)
        }
    }
}
