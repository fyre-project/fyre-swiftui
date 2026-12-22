import SwiftUI

#if os(visionOS)
import Spatial

/// Turns a view and the room it takes: `rotation3DLayout(.degrees(45), axis: .y)`, or `axis: (x: 0, y: 1, z: 0)`.
@available(visionOS 26.0, *)
public enum Rotation3DLayoutModifier: Sendable {
    case rotation3DLayout(Angle, axis: RotationAxis3D)
}

@available(visionOS 26.0, *)
extension Rotation3DLayoutModifier: RuntimeViewModifier {
    public static var baseName: String { "rotation3DLayout" }

    public init(syntax: ModifierCall) throws {
        let modifier = "Rotation3DLayoutModifier"
        try syntax.validateArguments(allowedLabels: ["axis"], maxUnlabeled: 1, modifier: modifier)
        let angle: Angle = try syntax.parseUnlabeledArgument(at: 0, name: "angle", modifier: modifier)
        guard let argument = syntax.argument(named: "axis") else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "axis")
        }
        if let axis = RotationAxis3D(syntax: argument.expression) {
            self = .rotation3DLayout(angle, axis: axis)
        } else if let tuple = Rotation3DEffectModifier.parseAxisTuple(syntax: argument.expression) {
            self = .rotation3DLayout(angle, axis: RotationAxis3D(x: tuple.x, y: tuple.y, z: tuple.z))
        } else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "axis", reason: "expected .x, .y, .z or (x:, y:, z:)"
            )
        }
    }

    public func body(content: Content) -> some View {
        switch self {
        case .rotation3DLayout(let angle, let axis):
            content.rotation3DLayout(angle, axis: axis)
        }
    }
}
#endif
