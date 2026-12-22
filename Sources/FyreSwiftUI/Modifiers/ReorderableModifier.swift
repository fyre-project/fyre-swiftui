import SwiftUI

#if !os(tvOS)

/// Lets people drag the children of a container to another place, inside a view with `reorderContainer`.
///
/// A page writes `reorderable()` on the container of the items, such as a `<LazyVGrid>`. Where items can go from one
/// container to another, each one gets a name: `reorderable(collectionID: "done")`. Only on OS 27.
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ReorderableModifier: Sendable {
    case reorderable(collectionID: String?)
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ReorderableModifier: RuntimeViewModifier {
    public static var baseName: String { "reorderable" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["collectionID"], modifier: "ReorderableModifier")
        self = .reorderable(collectionID: try syntax.parseOptionalArgument(named: "collectionID", modifier: "ReorderableModifier"))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .reorderable(let collectionID):
            ReorderableModifierBody(collectionID: collectionID, content: content)
        }
    }
}

private struct ReorderableModifierBody<Content: View>: View {
    let collectionID: String?
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let owner = node ?? fyreContext.node
        content.transformEnvironment(\.fyreDynamicListActions) { actions in
            guard let owner else { return }
            actions.reorderable = FyreDynamicListActions.ReorderableCollection(
                ownerNodeID: owner.id,
                collectionID: collectionID
            )
        }
    }
}
#endif
