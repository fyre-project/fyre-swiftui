import SwiftUI

/// Modifier for setting the style of labeled content.
enum LabeledContentStyleModifier: @unchecked Sendable {
    case labeledContentStyle(AnyLabeledContentStyle)
}

extension LabeledContentStyleModifier: RuntimeViewModifier {
    static var baseName: String { "labeledContentStyle" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "LabeledContentStyleModifier")
        guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ AnyLabeledContentStyle(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "LabeledContentStyleModifier", argument: "style")
        }
        self = .labeledContentStyle(value0)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .labeledContentStyle(let value0):
            _content.labeledContentStyle(value0)
        }
    }
}
