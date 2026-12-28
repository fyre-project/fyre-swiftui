import SwiftUI
/// Keeps an element as far away from the edges of the window as the system does with its own content. `scenePadding()` counts for all edges.
///
/// ```vml
/// <VStack style="scenePadding(.horizontal)">
///     <Text>High tide at 14:20</Text>
/// </VStack>
/// ```
///
/// `scenePadding(.minimum, edges: .horizontal)` is the least that the system finds good. An Apple Watch also has `.navigationBar`.
enum ScenePaddingModifier: @unchecked Sendable {
    case scenePadding(Edge.Set)
    case padding(ScenePadding, edges: Edge.Set)
}

extension ScenePaddingModifier: RuntimeViewModifier {
    static var baseName: String { "scenePadding" }

    init(syntax: ModifierCall) throws {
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
    func body(content _content: Content) -> some View {
        switch self {
        case .scenePadding(let edges):
            _content.scenePadding(edges)
        case .padding(let padding, let edges):
            _content.scenePadding(padding, edges: edges)
        }
    }
}

extension ScenePadding: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ScenePadding") {
        case "minimum": self = .minimum
        #if os(watchOS)
        case "navigationBar": self = .navigationBar
        #endif
        default: return nil
        }
    }
}
