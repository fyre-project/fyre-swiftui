import SwiftUI
/// Lets VoiceOver read a text letter by letter, and a number digit by digit. `speechSpellsOutCharacters(false)` leaves that to VoiceOver.
///
/// ```vml
/// <Text style="speechSpellsOutCharacters()">QX7</Text>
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
