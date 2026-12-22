import SwiftUI

#if os(visionOS)

/// Scales a view to fit the room it has, keeping its proportions in three dimensions: `scaledToFit3D()`.
@available(visionOS 26.0, *)
public enum ScaledToFit3DModifier: Sendable {
    case scaledToFit3D
}

@available(visionOS 26.0, *)
extension ScaledToFit3DModifier: RuntimeViewModifier {
    public static var baseName: String { "scaledToFit3D" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ScaledToFit3DModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 0, modifier: modifier)
        self = .scaledToFit3D
    }

    public func body(content: Content) -> some View {
        content.scaledToFit3D()
    }
}
#endif
