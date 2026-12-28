import SwiftUI

/// Chooses the word on the Return key of the keyboard on the screen: `.done`, `.go`, `.send`, `.join`, `.route`, `.search`, `.return`, `.next` or
/// `.continue`.
///
/// ```vml
/// <TextField name="query" style="submitLabel(.search)" />
/// ```
enum SubmitLabelModifier: @unchecked Sendable {
    case submitLabel(SubmitLabel)
}

extension SubmitLabelModifier: RuntimeViewModifier {
    static var baseName: String { "submitLabel" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SubmitLabelModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SubmitLabelModifier", argument: "submitLabel")
        }
        guard let value = SubmitLabel(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SubmitLabelModifier",
                argument: "submitLabel",
                reason: "could not parse '\(arg.expression.boundedDescription())' as SubmitLabel"
            )
        }
        self = .submitLabel(value)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .submitLabel(let value):
            _content.submitLabel(value)
        }
    }
}

extension SubmitLabel: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SubmitLabel") else {
            return nil
        }

        switch name {
        case "done":
            self = .done
        case "go":
            self = .go
        case "send":
            self = .send
        case "join":
            self = .join
        case "route":
            self = .route
        case "search":
            self = .search
        case "return":
            self = .return
        case "next":
            self = .next
        case "continue":
            self = .continue
        default:
            return nil
        }
    }
}
