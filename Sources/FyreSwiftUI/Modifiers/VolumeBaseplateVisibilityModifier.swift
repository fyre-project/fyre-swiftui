import SwiftUI

#if os(visionOS)

/// Whether a volume shows its floor: `volumeBaseplateVisibility(.hidden)`, or `.visible` or `.automatic`.
enum VolumeBaseplateVisibilityModifier: Sendable {
    case volumeBaseplateVisibility(Visibility)
}

extension VolumeBaseplateVisibilityModifier: RuntimeViewModifier {
    static var baseName: String { "volumeBaseplateVisibility" }

    init(syntax: ModifierCall) throws {
        let modifier = "VolumeBaseplateVisibilityModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .volumeBaseplateVisibility(try syntax.parseUnlabeledArgument(at: 0, name: "visibility", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .volumeBaseplateVisibility(let visibility):
            content.volumeBaseplateVisibility(visibility)
        }
    }
}
#endif
