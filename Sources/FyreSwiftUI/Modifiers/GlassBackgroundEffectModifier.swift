import SwiftUI

#if os(visionOS)
/// visionOS spatial glass backing modifier (`glassBackgroundEffect(...)`).
///
/// ## Examples
/// * `glassBackgroundEffect()`
/// * `glassBackgroundEffect(displayMode: .always)`
/// * `glassBackgroundEffect(in: .rect(cornerRadius: 20))`
/// * `glassBackgroundEffect(in: .capsule, displayMode: .implicit)`
public enum GlassBackgroundEffectModifier: @unchecked Sendable {
    case automatic(displayMode: GlassBackgroundDisplayMode)
    case shaped(shape: AnyInsettableShape, displayMode: GlassBackgroundDisplayMode)
}

extension GlassBackgroundEffectModifier: RuntimeViewModifier {
    public static var baseName: String { "glassBackgroundEffect" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["in", "displayMode"],
            maxUnlabeled: 0,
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

        if let shapeArg = syntax.argument(named: "in") {
            guard let shape = AnyInsettableShape(syntax: shapeArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassBackgroundEffectModifier",
                    argument: "in",
                    reason: "expected an InsettableShape such as .rect(cornerRadius: 20), .capsule, or .circle"
                )
            }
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
}
#endif
