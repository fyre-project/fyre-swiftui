import Spatial
import SwiftUI

#if os(visionOS)

/// Moves, turns and scales a view in space:
/// `transform3DEffect(AffineTransform3D(translation: Vector3D(z: 20)))`.
public enum Transform3DEffectModifier: Sendable {
    case transform3DEffect(AffineTransform3D)
}

extension Transform3DEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "transform3DEffect" }

    public init(syntax: ModifierCall) throws {
        let modifier = "Transform3DEffectModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .transform3DEffect(try syntax.parseUnlabeledArgument(at: 0, name: "transform", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .transform3DEffect(let transform):
            content.transform3DEffect(transform)
        }
    }
}
#endif
