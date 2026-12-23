import SwiftUI

#if os(visionOS)

/// How far a view may reach out of its window before it is cut off: `preferredWindowClippingMargins(100)`,
/// or `preferredWindowClippingMargins([.top, .front], 100)` for some edges.
@available(visionOS 26.0, *)
public enum PreferredWindowClippingMarginsModifier: Sendable {
    case preferredWindowClippingMargins(Edge3D.Set, length: CGFloat?)
}

@available(visionOS 26.0, *)
extension PreferredWindowClippingMarginsModifier: RuntimeViewModifier {
    public static var baseName: String { "preferredWindowClippingMargins" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PreferredWindowClippingMarginsModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 2, modifier: modifier)
        // As in Swift, the edges can be left out.
        let hasEdges = syntax.unlabeledArgument(at: 1) != nil
        let edges: Edge3D.Set = hasEdges
            ? try syntax.parseUnlabeledArgument(at: 0, name: "edges", modifier: modifier) : .all
        let index = hasEdges ? 1 : 0
        guard syntax.unlabeledArgument(at: index) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "length")
        }
        let length: CGFloat? = try syntax.parseOptionalUnlabeledArgument(at: index, name: "length", modifier: modifier)
        self = .preferredWindowClippingMargins(edges, length: length)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .preferredWindowClippingMargins(let edges, let length):
            content.preferredWindowClippingMargins(edges, length)
        }
    }
}
#endif
