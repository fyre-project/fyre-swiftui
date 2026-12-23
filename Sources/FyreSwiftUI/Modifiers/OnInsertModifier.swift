import SwiftUI
import FyreBridge
import UniformTypeIdentifiers

/// Modifier for handling insert actions on dynamic view content (e.g., `ForEach`).
/// Propagates the insert action through `EnvironmentValues.fyreDynamicListActions`
/// without replacing `content`.
public enum OnInsertModifier: Sendable {
    case onInsert(of: [UTType], perform: String)
}

extension OnInsertModifier: RuntimeViewModifier {
    public static var baseName: String { "onInsert" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["of", "perform"],
            maxUnlabeled: 0,
            modifier: "OnInsertModifier"
        )

        let contentTypes = try syntax.contentTypes(named: "of", modifier: "OnInsertModifier")

        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnInsertModifier").rawValue
        } ?? "insert"

        self = .onInsert(of: contentTypes, perform: perform)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onInsert(let contentTypes, let perform):
            OnInsertModifierBody(
                contentTypes: contentTypes,
                eventName: perform,
                content: _content
            )
        }
    }
}

private struct OnInsertModifierBody<Content: View>: View {
    let contentTypes: [UTType]
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content.transformEnvironment(\.fyreDynamicListActions) { actions in
            guard !frozen, let activeNode else { return }
            actions.onInsert = FyreDynamicListActions.InsertAction(
                ownerNodeID: activeNode.id,
                contentTypes: contentTypes,
                eventName: eventName
            )
        }
    }
}
