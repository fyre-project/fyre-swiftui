import SwiftUI

/// Modifier for making views focusable: `focusable()`, or `focusable(interactions: .edit)`.
public enum FocusableModifier: @unchecked Sendable {
    case focusable(Bool, interactions: FocusInteractions?)
}

extension FocusableModifier: RuntimeViewModifier {
    public static var baseName: String { "focusable" }

    public init(syntax: ModifierCall) throws {
        let modifier = "FocusableModifier"
        try syntax.validateArguments(allowedLabels: ["interactions"], maxUnlabeled: 1, modifier: modifier)
        let isFocusable: Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "isFocusable", default: true, modifier: modifier)
        let interactions: FocusInteractions? = try syntax.parseOptionalArgument(named: "interactions", modifier: modifier)
        self = .focusable(isFocusable, interactions: interactions)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .focusable(let isFocusable, nil):
            _content.focusable(isFocusable)
        case .focusable(let isFocusable, let interactions?):
            _content.focusable(isFocusable, interactions: interactions)
        }
    }
}

extension FocusInteractions: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var interactions: FocusInteractions = []
            for element in elements {
                guard let interaction = FocusInteractions(syntax: element) else { return nil }
                interactions.formUnion(interaction)
            }
            self = interactions
            return
        }
        switch syntax.memberName(allowingBase: "FocusInteractions") {
        case "activate": self = .activate
        case "edit": self = .edit
        case "automatic": self = .automatic
        default: return nil
        }
    }
}
