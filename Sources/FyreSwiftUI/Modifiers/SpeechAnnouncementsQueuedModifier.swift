import SwiftUI
/// Lets VoiceOver finish what it is saying before it reads a change. With `speechAnnouncementsQueued(false)`, the change comes at once.
///
/// ```vml
/// <Text style="speechAnnouncementsQueued()">Message 3 of 5</Text>
/// ```
enum SpeechAnnouncementsQueuedModifier: @unchecked Sendable {
    case speechAnnouncementsQueued(Bool)
}

extension SpeechAnnouncementsQueuedModifier: RuntimeViewModifier {
    static var baseName: String { "speechAnnouncementsQueued" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SpeechAnnouncementsQueuedModifier"
        )
        let value: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "value",
            default: true,
            modifier: "SpeechAnnouncementsQueuedModifier"
        )
        self = .speechAnnouncementsQueued(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .speechAnnouncementsQueued(let value):
            _content.speechAnnouncementsQueued(value)
        }
    }
}
