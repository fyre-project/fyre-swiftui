import SwiftUI
/// Makes the voice of VoiceOver higher, up to 1, or lower, down to -1.
///
/// ```vml
/// <Text style="speechAdjustedPitch(0.5)">Is anybody there?</Text>
/// ```
enum SpeechAdjustedPitchModifier: @unchecked Sendable {
    case speechAdjustedPitch(Double)
}

extension SpeechAdjustedPitchModifier: RuntimeViewModifier {
    static var baseName: String { "speechAdjustedPitch" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SpeechAdjustedPitchModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SpeechAdjustedPitchModifier", argument: "value")
        }
        guard let value = Double(finiteSyntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SpeechAdjustedPitchModifier",
                argument: "value",
                reason: "value must be a finite Double"
            )
        }
        self = .speechAdjustedPitch(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .speechAdjustedPitch(let value):
            _content.speechAdjustedPitch(value)
        }
    }
}
