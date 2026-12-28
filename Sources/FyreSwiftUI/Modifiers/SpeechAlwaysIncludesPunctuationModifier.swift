import SwiftUI
/// Lets VoiceOver read each comma and period, for example in code. `speechAlwaysIncludesPunctuation(false)` leaves that to VoiceOver.
///
/// ```vml
/// <Text style="speechAlwaysIncludesPunctuation()">print("Hello, Ada!")</Text>
/// ```
enum SpeechAlwaysIncludesPunctuationModifier: @unchecked Sendable {
    case speechAlwaysIncludesPunctuation(Bool)
}

extension SpeechAlwaysIncludesPunctuationModifier: RuntimeViewModifier {
    static var baseName: String { "speechAlwaysIncludesPunctuation" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SpeechAlwaysIncludesPunctuationModifier"
        )
        let value: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "value",
            default: true,
            modifier: "SpeechAlwaysIncludesPunctuationModifier"
        )
        self = .speechAlwaysIncludesPunctuation(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .speechAlwaysIncludesPunctuation(let value):
            _content.speechAlwaysIncludesPunctuation(value)
        }
    }
}
