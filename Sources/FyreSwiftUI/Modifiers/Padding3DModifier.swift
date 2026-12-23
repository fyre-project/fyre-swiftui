import SwiftUI

#if os(visionOS)

/// Padding in three dimensions: `padding3D()`, `padding3D(20)`, `padding3D(.front, 20)` or
/// `padding3D(EdgeInsets3D(front: 20, back: 10))`.
public enum Padding3DModifier: Sendable {
    case edges(Edge3D.Set, CGFloat?)
    case insets(EdgeInsets3D)
}

extension Padding3DModifier: RuntimeViewModifier {
    public static var baseName: String { "padding3D" }

    public init(syntax: ModifierCall) throws {
        let modifier = "Padding3DModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 2, modifier: modifier)
        guard let first = syntax.unlabeledArgument(at: 0) else {
            self = .edges(.all, nil)
            return
        }
        if syntax.arguments.count == 1 {
            if let insets = EdgeInsets3D(syntax: first.expression) {
                self = .insets(insets)
                return
            }
            if let length = CGFloat(finiteSyntax: first.expression) {
                self = .edges(.all, length)
                return
            }
        }
        let edges: Edge3D.Set = try syntax.parseUnlabeledArgument(at: 0, name: "edges", modifier: modifier)
        var length: CGFloat?
        if let second = syntax.unlabeledArgument(at: 1), !second.expression.isNil {
            guard let value = CGFloat(finiteSyntax: second.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "length", reason: "expected a number"
                )
            }
            length = value
        }
        self = .edges(edges, length)
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch self {
        case .edges(let edges, let length):
            content.padding3D(edges, length)
        case .insets(let insets):
            content.padding3D(insets)
        }
    }
}
#endif
