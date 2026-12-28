import SwiftUI

/// Fills what is around an element, such as the whole page of a stack. `for` is `.navigation` or `.navigationSplitView` on an iPhone, iPad and Apple
/// Watch, `.tabView` only on an Apple Watch, and `.window` on a Mac. The other systems have none of them.
///
/// ```vml
/// <NavigationStack>
///     <Text style="containerBackground(.blue, for: .navigation)">High tide at 14:20</Text>
/// </NavigationStack>
/// ```
///
/// `containerBackground(for: .navigation, content: :sea)` takes the background from a template. It can also have an `alignment`.
enum ContainerBackgroundModifier: @unchecked Sendable {
    case containerBackgroundStyle(AnyShapeStyle, for: ContainerBackgroundPlacement)
    case containerBackgroundContent(for: ContainerBackgroundPlacement, alignment: Alignment, content: ViewReference)
}

extension ContainerBackgroundModifier: RuntimeViewModifier {
    static var baseName: String { "containerBackground" }

    init(syntax: ModifierCall) throws {
        // Content-based variant: containerBackground(for:, alignment:, content:)
        if syntax.argument(named: "content") != nil || syntax.argument(named: "alignment") != nil {
            try syntax.validateArguments(allowedLabels: ["for", "alignment", "content"], maxUnlabeled: 0, modifier: "ContainerBackgroundModifier")
            guard let placement = syntax.argument(named: "for").flatMap({ ContainerBackgroundPlacement(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContainerBackgroundModifier", argument: "for")
            }
            guard let content = syntax.argument(named: "content").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContainerBackgroundModifier", argument: "content")
            }
            let alignment: Alignment = try syntax.parseDefaultArgument(named: "alignment", default: .center, modifier: "ContainerBackgroundModifier")
            self = .containerBackgroundContent(for: placement, alignment: alignment, content: content)
            return
        }

        // Style-based variant: containerBackground(_ style, for:)
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: "ContainerBackgroundModifier")
        guard let style = syntax.unlabeledArgument(at: 0).flatMap({ AnyShapeStyle(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContainerBackgroundModifier", argument: "style")
        }
        guard let placement = syntax.argument(named: "for").flatMap({ ContainerBackgroundPlacement(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContainerBackgroundModifier", argument: "for")
        }
        self = .containerBackgroundStyle(style, for: placement)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .containerBackgroundStyle(let style, for: let placement):
            _content.containerBackground(style, for: placement)
        case .containerBackgroundContent(for: let placement, alignment: let alignment, content: let content):
            ContainerBackgroundSlotBody(content: _content, placement: placement, alignment: alignment, viewRef: content)
        }
    }
}

private struct ContainerBackgroundSlotBody<Content: View>: View {
    let content: Content
    let placement: ContainerBackgroundPlacement
    let alignment: Alignment
    let viewRef: ViewReference

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var activeNamespace: Namespace.ID? { fyreNamespace ?? fyreContext.namespace }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.containerBackground(for: placement, alignment: alignment) {
            if let activeNode, let activeSession {
                let resolvedContext = fyreContext.isAttached
                    ? fyreContext.withNode(activeNode).withFrozenSnapshot(effectiveFrozen)
                    : FyreRenderContext(session: activeSession, node: activeNode, namespace: activeNamespace, isFrozenSnapshot: effectiveFrozen)
                viewRef
                    .environment(activeNode)
                    .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                    .environment(\.fyreContext, resolvedContext)
                    .environment(\.fyreIsFrozenSnapshot, effectiveFrozen)
            } else if let activeNode {
                viewRef
                    .environment(activeNode)
                    .environment(\.fyreContext, fyreContext.withNode(activeNode).withFrozenSnapshot(effectiveFrozen))
                    .environment(\.fyreIsFrozenSnapshot, effectiveFrozen)
            } else if let activeSession {
                viewRef
                    .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                    .environment(\.fyreContext, FyreRenderContext(session: activeSession, namespace: activeNamespace, isFrozenSnapshot: effectiveFrozen))
                    .environment(\.fyreIsFrozenSnapshot, effectiveFrozen)
            } else {
                viewRef
                    .environment(\.fyreIsFrozenSnapshot, effectiveFrozen)
            }
        }
    }
}
