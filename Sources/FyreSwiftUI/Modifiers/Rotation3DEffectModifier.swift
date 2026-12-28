import SwiftUI

/// Turns an element around an axis, as if it stood in a room. `perspective` says how strong that looks.
///
/// ```vml
/// <Image systemName="creditcard" style="rotation3DEffect(.degrees(45), axis: (x: 0, y: 1, z: 0), perspective: 0.5)" />
/// ```
///
/// `anchor` is the point through which the axis goes, and `anchorZ` how far in front of the element or behind it that is.
enum Rotation3DEffectModifier: @unchecked Sendable {
    case rotation3DEffect(SwiftUICore.Angle, axis: (x: CoreFoundation.CGFloat, y: CoreFoundation.CGFloat, z: CoreFoundation.CGFloat), anchor: SwiftUICore.UnitPoint, anchorZ: CoreFoundation.CGFloat, perspective: CoreFoundation.CGFloat)
}

extension Rotation3DEffectModifier: RuntimeViewModifier {
    static var baseName: String { "rotation3DEffect" }

    init(syntax: ModifierCall) throws {
        var errors: [Error] = []
        do {
            try syntax.validateArguments(
                allowedLabels: ["axis", "anchor", "anchorZ", "perspective"],
                maxUnlabeled: 1,
                modifier: "Rotation3DEffectModifier"
            )
            guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ SwiftUICore.Angle(syntax: $0.expression) }),
                  value0.degrees.isFinite else {
                throw ModifierParseError.missingRequiredArgument(modifier: "Rotation3DEffectModifier", argument: "angle")
            }
            guard let axis = syntax.argument(named: "axis").flatMap({ Self.parseAxisTuple(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "Rotation3DEffectModifier", argument: "axis")
            }
            let anchor: SwiftUICore.UnitPoint = try syntax.parseDefaultArgument(named: "anchor", default: .center, modifier: "Rotation3DEffectModifier")
            let anchorZ: CoreFoundation.CGFloat = try syntax.parseDefaultArgument(named: "anchorZ", default: 0, modifier: "Rotation3DEffectModifier")
            let perspective: CoreFoundation.CGFloat = try syntax.parseDefaultArgument(named: "perspective", default: 1, modifier: "Rotation3DEffectModifier")
            guard anchorZ.isFinite else {
                throw ModifierParseError.invalidArgumentValue(modifier: "Rotation3DEffectModifier", argument: "anchorZ", reason: "anchorZ must be finite")
            }
            guard perspective.isFinite else {
                throw ModifierParseError.invalidArgumentValue(modifier: "Rotation3DEffectModifier", argument: "perspective", reason: "perspective must be finite")
            }
            self = .rotation3DEffect(value0, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective)
            return
        } catch {
            errors.append(error)
        }
        throw ModifierParseError.noMatchingVariant(modifier: "Rotation3DEffectModifier", errors: errors)
    }

    /// Parse a tuple expression like `(x: 1, y: 0, z: 0)` or `(1, 0, 0)` with finite,
    /// non-zero entries. Rejects degenerate `(0, 0, 0)` axes and mixed/duplicate labels.
    static func parseAxisTuple(syntax: ModifierExpr) -> (x: CGFloat, y: CGFloat, z: CGFloat)? {
        guard case .tuple(let elements) = syntax,
              elements.count == 3 else {
            return nil
        }

        let allUnlabeled = elements.allSatisfy { $0.label == nil }
        if allUnlabeled {
            guard let x = CGFloat(finiteSyntax: elements[0].expression),
                  let y = CGFloat(finiteSyntax: elements[1].expression),
                  let z = CGFloat(finiteSyntax: elements[2].expression),
                  !(x == 0 && y == 0 && z == 0) else {
                return nil
            }
            return (x: x, y: y, z: z)
        }

        var x: CGFloat?
        var y: CGFloat?
        var z: CGFloat?

        for element in elements {
            guard let label = element.label else { return nil }
            switch label {
            case "x":
                guard x == nil, let v = CGFloat(finiteSyntax: element.expression) else { return nil }
                x = v
            case "y":
                guard y == nil, let v = CGFloat(finiteSyntax: element.expression) else { return nil }
                y = v
            case "z":
                guard z == nil, let v = CGFloat(finiteSyntax: element.expression) else { return nil }
                z = v
            default:
                return nil
            }
        }

        if let x, let y, let z, !(x == 0 && y == 0 && z == 0) {
            return (x: x, y: y, z: z)
        }
        return nil
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .rotation3DEffect(let value0, axis: let axis, anchor: let anchor, anchorZ: let anchorZ, perspective: let perspective):
            #if os(visionOS)
            let _ = (anchorZ, perspective)
            _content.rotation3DEffect(value0, axis: axis, anchor: UnitPoint3D(x: anchor.x, y: anchor.y, z: 0.5))
            #else
            _content.rotation3DEffect(value0, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective)
            #endif
        }
    }
}
