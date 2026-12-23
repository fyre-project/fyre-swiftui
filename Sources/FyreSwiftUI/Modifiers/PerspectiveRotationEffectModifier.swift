import SwiftUI

#if os(visionOS)

/// Turns a flat view and draws it in perspective, as on the other platforms:
/// `perspectiveRotationEffect(.degrees(45), axis: (x: 0, y: 1, z: 0), perspective: 0.5)`.
public enum PerspectiveRotationEffectModifier: Sendable {
    case perspectiveRotationEffect(
        Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint, anchorZ: CGFloat, perspective: CGFloat
    )
}

extension PerspectiveRotationEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "perspectiveRotationEffect" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PerspectiveRotationEffectModifier"
        try syntax.validateArguments(
            allowedLabels: ["axis", "anchor", "anchorZ", "perspective"], maxUnlabeled: 1, modifier: modifier
        )
        let angle: Angle = try syntax.parseUnlabeledArgument(at: 0, name: "angle", modifier: modifier)
        guard let axis = syntax.argument(named: "axis")
            .flatMap({ Rotation3DEffectModifier.parseAxisTuple(syntax: $0.expression) })
        else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "axis", reason: "expected a tuple such as (x: 0, y: 1, z: 0)"
            )
        }
        let anchor: UnitPoint = try syntax.parseDefaultArgument(named: "anchor", default: .center, modifier: modifier)
        let anchorZ: CGFloat = try syntax.parseDefaultArgument(named: "anchorZ", default: 0, modifier: modifier)
        let perspective: CGFloat = try syntax.parseDefaultArgument(
            named: "perspective", default: 1, modifier: modifier
        )
        guard angle.degrees.isFinite, anchorZ.isFinite, perspective.isFinite else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "angle", reason: "the numbers must be finite"
            )
        }
        self = .perspectiveRotationEffect(
            angle, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case let .perspectiveRotationEffect(angle, axis, anchor, anchorZ, perspective):
            content.perspectiveRotationEffect(
                angle, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective
            )
        }
    }
}
#endif
