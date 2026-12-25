import SwiftUI

#if os(visionOS)
/// visionOS spatial glass backing modifier (`glassBackgroundEffect(...)`).
///
/// ## Examples
/// * `glassBackgroundEffect()`
/// * `glassBackgroundEffect(displayMode: .always)`
/// * `glassBackgroundEffect(in: .rect(cornerRadius: 20))`
/// * `glassBackgroundEffect(in: .capsule, displayMode: .implicit)`
/// * `glassBackgroundEffect(.plate)`, from visionOS 2.4, with `.automatic`, `.feathered` or `.feathered(padding: 20)`
public enum GlassBackgroundEffectModifier: @unchecked Sendable {
    /// SwiftUI's effects. The features of `feathered` are all that a page can change.
    public enum Effect: Sendable {
        case automatic, plate
        case feathered(padding: CGFloat?, softEdgeRadius: CGFloat?)
    }

    case automatic(displayMode: GlassBackgroundDisplayMode)
    case shaped(shape: AnyInsettableShape, displayMode: GlassBackgroundDisplayMode)
    case effect(Effect, shape: AnyInsettableShape?, displayMode: GlassBackgroundDisplayMode)
}

extension GlassBackgroundEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "glassBackgroundEffect" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["in", "displayMode"],
            maxUnlabeled: 1,
            modifier: "GlassBackgroundEffectModifier"
        )

        let displayMode: GlassBackgroundDisplayMode
        if let modeArg = syntax.argument(named: "displayMode") {
            guard let parsed = Self.parseDisplayMode(modeArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassBackgroundEffectModifier",
                    argument: "displayMode",
                    reason: "expected .always, .implicit, or .never"
                )
            }
            displayMode = parsed
        } else {
            displayMode = .always
        }

        var shape: AnyInsettableShape?
        if let shapeArg = syntax.argument(named: "in") {
            guard let parsed = AnyInsettableShape(syntax: shapeArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassBackgroundEffectModifier",
                    argument: "in",
                    reason: "expected an InsettableShape such as .rect(cornerRadius: 20), .capsule, or .circle"
                )
            }
            shape = parsed
        }

        if let argument = syntax.unlabeledArgument(at: 0) {
            guard let effect = Self.parseEffect(argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassBackgroundEffectModifier",
                    argument: "effect",
                    reason: "expected .automatic, .plate, .feathered or .feathered(padding:)"
                )
            }
            guard #available(visionOS 2.4, *) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassBackgroundEffectModifier", argument: "effect", reason: "needs visionOS 2.4"
                )
            }
            self = .effect(effect, shape: shape, displayMode: displayMode)
        } else if let shape {
            self = .shaped(shape: shape, displayMode: displayMode)
        } else {
            self = .automatic(displayMode: displayMode)
        }
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .automatic(let displayMode):
            _content.glassBackgroundEffect(displayMode: displayMode)
        case .shaped(let shape, let displayMode):
            _content.glassBackgroundEffect(in: shape, displayMode: displayMode)
        case .effect(let effect, let shape, let displayMode):
            if #available(visionOS 2.4, *) {
                switch effect {
                case .automatic:
                    glass(_content, .automatic, shape: shape, displayMode: displayMode)
                case .plate:
                    glass(_content, .plate, shape: shape, displayMode: displayMode)
                case .feathered(let padding?, let radius):
                    glass(_content, .feathered(padding: padding, softEdgeRadius: radius), shape: shape, displayMode: displayMode)
                case .feathered(nil, _):
                    glass(_content, .feathered, shape: shape, displayMode: displayMode)
                }
            } else {
                _content
            }
        }
    }

    @available(visionOS 2.4, *)
    @ViewBuilder
    private func glass(
        _ content: Content, _ effect: some GlassBackgroundEffect, shape: AnyInsettableShape?, displayMode: GlassBackgroundDisplayMode
    ) -> some View {
        if let shape {
            content.glassBackgroundEffect(effect, in: shape, displayMode: displayMode)
        } else {
            content.glassBackgroundEffect(effect, displayMode: displayMode)
        }
    }

    private static func parseDisplayMode(_ expr: ModifierExpr) -> GlassBackgroundDisplayMode? {
        guard case .member(let base, let name) = expr, base == nil else {
            return nil
        }
        switch name {
        case "always": return .always
        case "implicit": return .implicit
        case "never": return .never
        default: return nil
        }
    }

    private static func parseEffect(_ expr: ModifierExpr) -> Effect? {
        switch expr.memberName(allowingBase: "GlassBackgroundEffect") {
        case "automatic": return .automatic
        case "plate": return .plate
        case "feathered": return .feathered(padding: nil, softEdgeRadius: nil)
        default: break
        }
        guard case .call(let call) = expr, call.callee.memberName(allowingBase: "GlassBackgroundEffect") == "feathered",
              call.arguments.allSatisfy({ ["padding", "softEdgeRadius"].contains($0.label ?? "") }),
              let padding = call.argument(named: "padding").flatMap({ CGFloat(finiteSyntax: $0.expression) }) else {
            return nil
        }
        guard let written = call.argument(named: "softEdgeRadius"), !written.expression.isNil else {
            return .feathered(padding: padding, softEdgeRadius: nil)
        }
        guard let radius = CGFloat(finiteSyntax: written.expression) else { return nil }
        return .feathered(padding: padding, softEdgeRadius: radius)
    }
}
#endif
