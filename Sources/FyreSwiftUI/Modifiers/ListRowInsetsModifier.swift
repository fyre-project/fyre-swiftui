import SwiftUI

/// The space around the content of a row: `listRowInsets(EdgeInsets(…))`, or some edges from OS 26, as
/// `listRowInsets(.leading, 20)`.
public enum ListRowInsetsModifier: @unchecked Sendable {
    case listRowInsets(EdgeInsets?)
    case edges(Edge.Set, CGFloat?)
}

extension ListRowInsetsModifier: RuntimeViewModifier {
    public static var baseName: String { "listRowInsets" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 2, modifier: "ListRowInsetsModifier")
        if syntax.arguments.count == 2 {
            self = try Self.edges(syntax)
            return
        }
        let value0: EdgeInsets? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "insets", modifier: "ListRowInsetsModifier")
        if let value0 {
            guard value0.top.isFinite, value0.leading.isFinite, value0.bottom.isFinite, value0.trailing.isFinite else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ListRowInsetsModifier",
                    argument: "insets",
                    reason: "EdgeInsets values must be finite"
                )
            }
        }
        self = .listRowInsets(value0)
    }

    private static func edges(_ syntax: ModifierCall) throws -> Self {
        let modifier = "ListRowInsetsModifier"
        guard let edges = syntax.unlabeledArgument(at: 0).flatMap({ Edge.Set(syntax: $0.expression) }) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "edges", reason: "expected a set of edges")
        }
        let length: CGFloat? = try syntax.parseOptionalUnlabeledArgument(at: 1, name: "length", modifier: modifier)
        if let length, !length.isFinite {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "length", reason: "must be finite")
        }
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "edges", reason: "needs OS 26")
        }
        return .edges(edges, length)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .listRowInsets(let value0):
            if let value0 {
                if value0.top.isFinite, value0.leading.isFinite, value0.bottom.isFinite, value0.trailing.isFinite {
                    _content.listRowInsets(value0)
                } else {
                    _content
                }
            } else {
                _content.listRowInsets(Optional<EdgeInsets>.none)
            }
        case .edges(let edges, let length):
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
                _content.listRowInsets(edges, length)
            } else {
                _content
            }
        }
    }
}
