import SwiftUI

#if os(macOS)

/// How the previews of several items look while they are over the place for them: `dropPreviewsFormation(.pile)`.
@available(macOS 26.0, *)
public enum DropPreviewsFormationModifier: Sendable {
    case dropPreviewsFormation(DragDropPreviewsFormation)
}

@available(macOS 26.0, *)
extension DropPreviewsFormationModifier: RuntimeViewModifier {
    public static var baseName: String { "dropPreviewsFormation" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DropPreviewsFormationModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let formation: DragDropPreviewsFormation = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "formation", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "formation")
        }
        self = .dropPreviewsFormation(formation)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .dropPreviewsFormation(let formation):
            content.dropPreviewsFormation(formation)
        }
    }
}
#endif
