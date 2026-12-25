import SwiftUI
import FyreBridge

#if !os(macOS)

/// Full screen cover presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events.
///
/// ## Usage
/// ```html
/// <VStack style='fullScreenCover(isPresented: attr(showCover), content: :coverContent)'>
///     <Text template="coverContent">Full Screen Content</Text>
/// </VStack>
/// ```
///
/// - Note: Not on macOS, which has no full screen cover.
@MainActor
public enum FullScreenCoverModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, content: ViewReference)
}

extension FullScreenCoverModifier: RuntimeViewModifier {
    public static var baseName: String { "fullScreenCover" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["isPresented", "content"], maxUnlabeled: 0, modifier: "FullScreenCoverModifier")
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FullScreenCoverModifier", argument: "isPresented")
        }
        guard let content = syntax.argument(named: "content").flatMap({ ViewReference(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FullScreenCoverModifier", argument: "content")
        }
        self = .isPresented(isPresented: isPresented, content: content)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        FullScreenCoverModifierBody(modifier: self, content: _content)
    }
}

private struct FullScreenCoverModifierBody: View {
    let modifier: FullScreenCoverModifier
    let content: FullScreenCoverModifier.Content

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
        if let activeNode, let activeSession {
            let resolvedContext = fyreContext.isAttached
                ? fyreContext.withNode(activeNode).withFrozenSnapshot(false)
                : FyreRenderContext(session: activeSession, node: activeNode, namespace: activeNamespace, isFrozenSnapshot: false)
            switch modifier {
            case .isPresented(let isPresented, let coverContent):
                let binding = effectiveFrozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                let forms = FyreStyleContent(opener: activeNode, session: activeSession, isPresented: isPresented, slots: [coverContent], isSheet: true)
                FyreStylePresentation(isPresented: binding, formsInside: forms) { binding, state in
                    content.fullScreenCover(isPresented: binding, onDismiss: activeSession.removeClosedDialogHosts) {
                        SwiftUI.VStack { coverContent }
                            .environment(activeNode)
                            .environment(\.fyreOpener, activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { isPresented.value(on: activeNode) && !state.isClosedByUser }))
                    }
                }
            }
        } else {
            content
        }
    }
}
#endif
