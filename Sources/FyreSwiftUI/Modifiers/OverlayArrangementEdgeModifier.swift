import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// Where a part of an overlay arrangement goes: `style="overlayArrangementEdge(.bottom)"` or `.top` when it is above
/// and below, `.leading` or `.trailing` when it is side by side, or `nil`.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum OverlayArrangementEdgeModifier: Sendable {
    case overlayArrangementEdge(VerticalEdge?, HorizontalEdge?)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension OverlayArrangementEdgeModifier: RuntimeViewModifier {
    public static var baseName: String { "overlayArrangementEdge" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OverlayArrangementEdgeModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "edge")
        }
        if argument.expression.isNil {
            self = .overlayArrangementEdge(nil, nil)
        } else if let edge = VerticalEdge(syntax: argument.expression) {
            self = .overlayArrangementEdge(edge, nil)
        } else if let edge = HorizontalEdge(syntax: argument.expression) {
            self = .overlayArrangementEdge(nil, edge)
        } else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "edge", reason: "expected .top, .bottom, .leading, .trailing or nil"
            )
        }
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch self {
        case .overlayArrangementEdge(let edge?, _):
            content.overlayArrangementEdge(edge)
        case .overlayArrangementEdge(_, let edge?):
            content.overlayArrangementEdge(edge)
        case .overlayArrangementEdge:
            content.overlayArrangementEdge(nil as VerticalEdge?).overlayArrangementEdge(nil as HorizontalEdge?)
        }
    }
}
#endif
