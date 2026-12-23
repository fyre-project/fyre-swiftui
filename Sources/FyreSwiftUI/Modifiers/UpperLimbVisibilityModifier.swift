import SwiftUI

#if os(visionOS)

/// Whether the hands and arms of the person show in front of an immersive scene:
/// `upperLimbVisibility(.hidden)`, or `.visible` or `.automatic`.
public enum UpperLimbVisibilityModifier: Sendable {
    case upperLimbVisibility(Visibility)
}

extension UpperLimbVisibilityModifier: RuntimeViewModifier {
    public static var baseName: String { "upperLimbVisibility" }

    public init(syntax: ModifierCall) throws {
        let modifier = "UpperLimbVisibilityModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .upperLimbVisibility(try syntax.parseUnlabeledArgument(at: 0, name: "visibility", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .upperLimbVisibility(let visibility):
            content.upperLimbVisibility(visibility)
        }
    }
}
#endif
