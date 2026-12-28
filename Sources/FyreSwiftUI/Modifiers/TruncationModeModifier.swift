import SwiftUI
/// Says which part of a text is missing when it is too long: `.head`, `.middle` or `.tail`.
///
/// ```vml
/// <Text style="lineLimit(1).truncationMode(.middle)">Bill for the boats in the harbor, December 2026.pdf</Text>
/// ```
enum TruncationModeModifier: @unchecked Sendable {
    case truncationMode(Text.TruncationMode)
}

extension TruncationModeModifier: RuntimeViewModifier {
    static var baseName: String { "truncationMode" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TruncationModeModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "TruncationModeModifier", argument: "mode")
        }
        guard let mode = Text.TruncationMode(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "TruncationModeModifier",
                argument: "mode",
                reason: "could not parse '\(arg.expression.boundedDescription())' as Text.TruncationMode"
            )
        }
        self = .truncationMode(mode)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .truncationMode(let mode):
            _content.truncationMode(mode)
        }
    }
}
