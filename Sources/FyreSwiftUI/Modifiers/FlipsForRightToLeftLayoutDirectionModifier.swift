import SwiftUI

/// Mirrors an element where people write from right to left, for example an arrow.
///
/// ```vml
/// <Image systemName="arrow.right" style="flipsForRightToLeftLayoutDirection(true)" />
/// ```
enum FlipsForRightToLeftLayoutDirectionModifier: @unchecked Sendable {
    case flipsForRightToLeftLayoutDirection(Bool)
}

extension FlipsForRightToLeftLayoutDirectionModifier: RuntimeViewModifier {
    static var baseName: String { "flipsForRightToLeftLayoutDirection" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "FlipsForRightToLeftLayoutDirectionModifier")
        guard let enabled = syntax.unlabeledArgument(at: 0).flatMap({ Bool(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FlipsForRightToLeftLayoutDirectionModifier", argument: "enabled")
        }
        self = .flipsForRightToLeftLayoutDirection(enabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .flipsForRightToLeftLayoutDirection(let enabled):
            _content.flipsForRightToLeftLayoutDirection(enabled)
        }
    }
}
