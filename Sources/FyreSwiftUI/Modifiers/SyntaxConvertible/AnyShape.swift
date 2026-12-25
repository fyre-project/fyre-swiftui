import SwiftUI

/// A type-erased InsettableShape that can be parsed from syntax.
public struct AnyInsettableShape: InsettableShape, SyntaxConvertible {
    /// The shape itself, because SwiftUI looks at its type in some places.
    let base: any InsettableShape
    private let _path: @Sendable (CGRect) -> Path
    private let _inset: @Sendable (CGFloat) -> AnyInsettableShape

    public init<S: InsettableShape>(_ shape: S) {
        self.base = shape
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
        guard let shape = ShapeSyntax.shape(from: syntax) else { return nil }
        self.init(shape)
    }
}

extension AnyShape: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let shape = ShapeSyntax.shape(from: syntax) else { return nil }
        self.init(shape)
    }
}

/// Reads a shape in its short form, such as `.circle` or `.rect(cornerRadius: 10)`, or by the name of its type,
/// such as `Circle()` or `RoundedRectangle(cornerRadius: 10)`.
private enum ShapeSyntax {
    static func shape(from syntax: ModifierExpr) -> (any InsettableShape)? {
        switch syntax {
        case .member(nil, "buttonBorder"): return ButtonBorderShape.buttonBorder
        case .member(nil, "capsule"): return Capsule()
        case .member(nil, "circle"): return Circle()
        case .member(nil, "containerRelative"): return ContainerRelativeShape()
        case .member(nil, "ellipse"): return Ellipse()
        case .member(nil, "rect"): return Rectangle()
        case .call(let call): return shape(from: call)
        default: return nil
        }
    }

    private static func shape(from call: ModifierCall) -> (any InsettableShape)? {
        let hasArguments = !call.arguments.isEmpty
        switch call.callee {
        case .identifier("Circle") where !hasArguments: return Circle()
        case .identifier("ContainerRelativeShape") where !hasArguments: return ContainerRelativeShape()
        case .identifier("Ellipse") where !hasArguments: return Ellipse()
        case .identifier("Rectangle") where !hasArguments: return Rectangle()
        case .member(nil, "capsule") where !hasArguments, .identifier("Capsule") where !hasArguments: return Capsule()
        case .member(nil, "capsule"), .identifier("Capsule"):
            guard call.arguments.count == 1,
                  let style = call.argument(named: "style").flatMap({ RoundedCornerStyle(syntax: $0.expression) }) else {
                return nil
            }
            return Capsule(style: style)
        case .member(nil, "rect") where !hasArguments: return Rectangle()
        case .member(nil, "rect"), .identifier("RoundedRectangle"), .identifier("UnevenRoundedRectangle"):
            return roundedRectangle(from: call.arguments)
        default: return nil
        }
    }

    private static func parseNonNegativeFiniteRadius(_ arg: ModifierArgument) -> CGFloat? {
        CGFloat(nonNegativeFiniteSyntax: arg.expression)
    }

    private static func roundedRectangle(from args: [ModifierArgument]) -> (any InsettableShape)? {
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
            return RoundedRectangle(cornerRadius: cornerRadius, style: resolvedStyle)
        }

        if let cornerSize {
            return RoundedRectangle(cornerSize: cornerSize, style: resolvedStyle)
        }

        if let cornerRadii {
            return UnevenRoundedRectangle(cornerRadii: cornerRadii, style: resolvedStyle)
        }

        let unevenRadii = RectangleCornerRadii(
            topLeading: topLeading ?? 0,
            bottomLeading: bottomLeading ?? 0,
            bottomTrailing: bottomTrailing ?? 0,
            topTrailing: topTrailing ?? 0
        )
        return UnevenRoundedRectangle(cornerRadii: unevenRadii, style: resolvedStyle)
    }
}
