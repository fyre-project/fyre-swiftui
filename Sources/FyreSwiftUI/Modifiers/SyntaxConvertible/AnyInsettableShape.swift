import SwiftUI

/// A type-erased InsettableShape that can be parsed from syntax.
///
/// Supports:
/// - Simple shapes: `.circle`, `.rect`, `.capsule`, `.ellipse`, `.buttonBorder`, `.containerRelative`
/// - Parameterized shapes: `.rect(cornerRadius: 10)`, `.capsule(style: .continuous)`
/// - Names of types: `RoundedRectangle(cornerRadius: 10)`, `UnevenRoundedRectangle(topLeadingRadius: 10)`,
///   `Capsule(style: .continuous)`, `Circle()`, `Ellipse()`, `Rectangle()`
public struct AnyInsettableShape: InsettableShape, SyntaxConvertible {
    private let _path: @Sendable (CGRect) -> Path
    private let _inset: @Sendable (CGFloat) -> AnyInsettableShape

    public init<S: InsettableShape>(_ shape: S) {
        self._path = { rect in shape.path(in: rect) }
        self._inset = { amount in AnyInsettableShape(shape.inset(by: amount)) }
    }

    public func path(in rect: CGRect) -> Path {
        _path(rect)
    }

    public func inset(by amount: CGFloat) -> AnyInsettableShape {
        _inset(amount)
    }

    public init?(syntax: ModifierExpr) {
        guard let shape = Self._parse(syntax: syntax) else { return nil }
        self = shape
    }

    private static func _parse(syntax: ModifierExpr) -> AnyInsettableShape? {
        // Handle simple member access (e.g., .circle, .rect)
        if case .member(let base, let name) = syntax,
           base == nil {
            switch name {
            case "buttonBorder":
                return AnyInsettableShape(.buttonBorder)
            case "capsule":
                return AnyInsettableShape(.capsule)
            case "circle":
                return AnyInsettableShape(.circle)
            case "containerRelative":
                return AnyInsettableShape(.containerRelative)
            case "ellipse":
                return AnyInsettableShape(.ellipse)
            case "rect":
                return AnyInsettableShape(.rect)
            default:
                return nil
            }
        }

        // Handle function calls (e.g., .rect(cornerRadius: 10), Capsule(style: .continuous))
        if case .call(let functionCall) = syntax {
            switch functionCall.callee {
            case .member(nil, "capsule"), .identifier("Capsule"):
                // .capsule(style: RoundedCornerStyle)
                let style: RoundedCornerStyle
                if let styleArg = functionCall.argument(named: "style") {
                    guard functionCall.arguments.count == 1,
                          let parsed = RoundedCornerStyle(syntax: styleArg.expression) else {
                        return nil
                    }
                    style = parsed
                } else {
                    guard functionCall.arguments.isEmpty else { return nil }
                    style = .continuous
                }
                return AnyInsettableShape(Capsule(style: style))

            case .member(nil, "rect"):
                return parseRect(from: functionCall)

            case .identifier("RoundedRectangle"), .identifier("UnevenRoundedRectangle"):
                return functionCall.arguments.isEmpty ? nil : parseRect(from: functionCall)

            case .identifier("Circle") where functionCall.arguments.isEmpty:
                return AnyInsettableShape(.circle)

            case .identifier("Ellipse") where functionCall.arguments.isEmpty:
                return AnyInsettableShape(.ellipse)

            case .identifier("Rectangle") where functionCall.arguments.isEmpty:
                return AnyInsettableShape(.rect)

            default:
                return nil
            }
        }

        return nil
    }

    private static func parseNonNegativeFiniteRadius(_ arg: ModifierArgument) -> CGFloat? {
        CGFloat(nonNegativeFiniteSyntax: arg.expression)
    }

    private static func parseRect(from functionCall: ModifierCall) -> AnyInsettableShape? {
        let args = functionCall.arguments
        if args.isEmpty {
            return AnyInsettableShape(.rect)
        }

        var cornerRadius: CGFloat?
        var cornerSize: CGSize?
        var cornerRadii: RectangleCornerRadii?
        var topLeading: CGFloat?
        var bottomLeading: CGFloat?
        var bottomTrailing: CGFloat?
        var topTrailing: CGFloat?
        var style: RoundedCornerStyle?

        for arg in args {
            switch arg.label {
            case "cornerRadius":
                guard cornerRadius == nil, let v = parseNonNegativeFiniteRadius(arg) else { return nil }
                cornerRadius = v
            case "cornerSize":
                guard cornerSize == nil,
                      let size = CGSize(syntax: arg.expression),
                      size.width.isFinite, size.width >= 0,
                      size.height.isFinite, size.height >= 0 else {
                    return nil
                }
                cornerSize = size
            case "cornerRadii":
                guard cornerRadii == nil,
                      let radii = RectangleCornerRadii(syntax: arg.expression) else {
                    return nil
                }
                cornerRadii = radii
            case "topLeadingRadius":
                guard topLeading == nil, let v = parseNonNegativeFiniteRadius(arg) else { return nil }
                topLeading = v
            case "bottomLeadingRadius":
                guard bottomLeading == nil, let v = parseNonNegativeFiniteRadius(arg) else { return nil }
                bottomLeading = v
            case "bottomTrailingRadius":
                guard bottomTrailing == nil, let v = parseNonNegativeFiniteRadius(arg) else { return nil }
                bottomTrailing = v
            case "topTrailingRadius":
                guard topTrailing == nil, let v = parseNonNegativeFiniteRadius(arg) else { return nil }
                topTrailing = v
            case "style":
                guard style == nil, let parsed = RoundedCornerStyle(syntax: arg.expression) else { return nil }
                style = parsed
            default:
                return nil
            }
        }

        let hasUneven = topLeading != nil || bottomLeading != nil || bottomTrailing != nil || topTrailing != nil
        let variantCount = (cornerRadius != nil ? 1 : 0)
            + (cornerSize != nil ? 1 : 0)
            + (cornerRadii != nil ? 1 : 0)
            + (hasUneven ? 1 : 0)

        guard variantCount == 1 else {
            return nil
        }

        let resolvedStyle = style ?? .continuous

        if let cornerRadius {
            return AnyInsettableShape(RoundedRectangle(cornerRadius: cornerRadius, style: resolvedStyle))
        }

        if let cornerSize {
            return AnyInsettableShape(RoundedRectangle(cornerSize: cornerSize, style: resolvedStyle))
        }

        if let cornerRadii {
            return AnyInsettableShape(UnevenRoundedRectangle(cornerRadii: cornerRadii, style: resolvedStyle))
        }

        let unevenRadii = RectangleCornerRadii(
            topLeading: topLeading ?? 0,
            bottomLeading: bottomLeading ?? 0,
            bottomTrailing: bottomTrailing ?? 0,
            topTrailing: topTrailing ?? 0
        )
        return AnyInsettableShape(UnevenRoundedRectangle(cornerRadii: unevenRadii, style: resolvedStyle))
    }
}
