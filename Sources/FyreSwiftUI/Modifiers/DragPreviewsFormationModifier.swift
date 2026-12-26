import SwiftUI

#if os(macOS)

/// How the previews of several items look while they are dragged: `dragPreviewsFormation(.pile)`.
enum DragPreviewsFormationModifier: Sendable {
    case dragPreviewsFormation(DragDropPreviewsFormation)
}

extension DragPreviewsFormationModifier: RuntimeViewModifier {
    static var baseName: String { "dragPreviewsFormation" }

    init(syntax: ModifierCall) throws {
        let modifier = "DragPreviewsFormationModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let formation: DragDropPreviewsFormation = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "formation", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "formation")
        }
        self = .dragPreviewsFormation(formation)
    }

    func body(content: Content) -> some View {
        switch self {
        case .dragPreviewsFormation(let formation):
            content.dragPreviewsFormation(formation)
        }
    }
}
#endif
