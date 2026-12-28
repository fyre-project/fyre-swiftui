import SwiftUI
import FyreBridge

#if !os(macOS)

/// Covers the whole screen with the content of a template, while the attribute is true. When it closes, the page hears `dismiss`, and writes the
/// attribute. `onDismiss` can name one more event, for when the cover is gone. A Mac has no such cover.
///
/// ```vml
/// <VStack showsPhoto="false" style="fullScreenCover(isPresented: attr(showsPhoto), content: :photo, onDismiss: closed)">
///     <Text>One photo</Text>
///     <Image template="photo" systemName="photo" />
/// </VStack>
/// ```
@MainActor
enum FullScreenCoverModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, content: ViewReference, onDismiss: String?)
}

extension FullScreenCoverModifier: RuntimeViewModifier {
    static var baseName: String { "fullScreenCover" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "content", "onDismiss"], maxUnlabeled: 0, modifier: "FullScreenCoverModifier"
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FullScreenCoverModifier", argument: "isPresented")
        }
        guard let content = syntax.argument(named: "content").flatMap({ ViewReference(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FullScreenCoverModifier", argument: "content")
        }
        let onDismiss = try syntax.argument(named: "onDismiss").map {
            try FyreEventName($0, modifier: "FullScreenCoverModifier").rawValue
        }
        self = .isPresented(isPresented: isPresented, content: content, onDismiss: onDismiss)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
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
            case .isPresented(let isPresented, let coverContent, let onDismiss):
                let binding = effectiveFrozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                let forms = FyreStyleContent(opener: activeNode, session: activeSession, isPresented: isPresented, slots: [coverContent], isSheet: true)
                FyreStylePresentation(isPresented: binding, formsInside: forms) { binding, state in
                    content.fullScreenCover(isPresented: binding, onDismiss: {
                        activeSession.sheetDidClose(of: activeNode, as: onDismiss, isFrozen: effectiveFrozen)
                    }, content: {
                        SwiftUI.VStack { coverContent }
                            .environment(activeNode)
                            .opened(by: activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { isPresented.value(on: activeNode) && !state.isClosedByUser }))
                    })
                }
            }
        } else {
            content
        }
    }
}
#endif
