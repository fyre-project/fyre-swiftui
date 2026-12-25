import SwiftUI
/// Modifier for adding scene-aware padding.
///
/// Usage:
/// ```html
/// <vstack modifiers="scenePadding()">...</vstack>
/// <vstack modifiers="scenePadding(.horizontal)">...</vstack>
/// <vstack modifiers="scenePadding(.all)">...</vstack>
/// <vstack modifiers="scenePadding(.minimum, edges: .horizontal)">...</vstack>
/// ```
public enum ScenePaddingModifier: @unchecked Sendable {
    case scenePadding(Edge.Set)
    case padding(ScenePadding, edges: Edge.Set)
}

extension ScenePaddingModifier: RuntimeViewModifier {
    public static var baseName: String { "scenePadding" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["edges"],
            maxUnlabeled: 1,
            modifier: "ScenePaddingModifier"
        )
        let padding = syntax.unlabeledArgument(at: 0).flatMap { ScenePadding(syntax: $0.expression) }
        if padding != nil || syntax.argument(named: "edges") != nil {
            guard let padding else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ScenePaddingModifier", argument: "padding", reason: "expected minimum"
                )
            }
            let edges: Edge.Set = try syntax.parseDefaultArgument(named: "edges", default: .all, modifier: "ScenePaddingModifier")
            self = .padding(padding, edges: edges)
            return
        }
        let edges: Edge.Set = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "edges",
            default: .all,
            modifier: "ScenePaddingModifier"
        )
        self = .scenePadding(edges)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .scenePadding(let edges):
            _content.scenePadding(edges)
        case .padding(let padding, let edges):
            _content.scenePadding(padding, edges: edges)
        }
    }
}

extension ScenePadding: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ScenePadding") {
        case "minimum": self = .minimum
        #if os(watchOS)
        case "navigationBar": self = .navigationBar
        #endif
        default: return nil
        }
    }
}
