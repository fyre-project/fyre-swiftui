import SwiftUI
/// Modifier for configuring VoiceOver to spell out characters.
///
/// Usage:
/// ```html
/// <text modifiers="speechSpellsOutCharacters()">ABC</text>
/// <text modifiers="speechSpellsOutCharacters(true)">ABC</text>
/// <text modifiers="speechSpellsOutCharacters(false)">ABC</text>
/// ```
enum SpeechSpellsOutCharactersModifier: @unchecked Sendable {
    case speechSpellsOutCharacters(Bool)
}

extension SpeechSpellsOutCharactersModifier: RuntimeViewModifier {
    static var baseName: String { "speechSpellsOutCharacters" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SpeechSpellsOutCharactersModifier"
        )
        let value: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "value",
            default: true,
            modifier: "SpeechSpellsOutCharactersModifier"
        )
        self = .speechSpellsOutCharacters(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .speechSpellsOutCharacters(let value):
            _content.speechSpellsOutCharacters(value)
        }
    }
}
