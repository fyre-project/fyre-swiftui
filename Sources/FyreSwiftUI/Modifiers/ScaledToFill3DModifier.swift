import SwiftUI

#if os(visionOS)

/// Scales a view to fill the room it has, keeping its proportions in three dimensions: `scaledToFill3D()`.
@available(visionOS 26.0, *)
public enum ScaledToFill3DModifier: Sendable {
    case scaledToFill3D
}

@available(visionOS 26.0, *)
extension ScaledToFill3DModifier: RuntimeViewModifier {
    public static var baseName: String { "scaledToFill3D" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ScaledToFill3DModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 0, modifier: modifier)
        self = .scaledToFill3D
    }

    public func body(content: Content) -> some View {
        content.scaledToFill3D()
    }
}
#endif
