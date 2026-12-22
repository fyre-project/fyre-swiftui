import SwiftUI
import FyreBridge

/// Full screen cover presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events.
///
/// ## Usage
/// ```html
/// <VStack style='fullScreenCover(isPresented: attr(showCover), content: :coverContent)'>
///     <Text template="coverContent">Full Screen Content</Text>
/// </VStack>
/// ```
///
/// - Note: Only available on iOS/tvOS/watchOS. On macOS, falls back to `.sheet`.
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
        if !effectiveFrozen, let activeNode, let activeSession {
            let resolvedContext = fyreContext.isAttached
                ? fyreContext.withNode(activeNode).withFrozenSnapshot(false)
                : FyreRenderContext(session: activeSession, node: activeNode, namespace: activeNamespace, isFrozenSnapshot: false)
            switch modifier {
            case .isPresented(let isPresented, let coverContent):
                let binding = isPresented.presentationBinding(node: activeNode, session: activeSession)
                FyreStylePresentation(isPresented: binding) { binding in
                    #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
                    content.fullScreenCover(isPresented: binding, onDismiss: activeSession.removeClosedDialogHosts) {
                        coverContent
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { binding.wrappedValue }))
                    }
                    #else
                    // fullScreenCover is not available on macOS, fall back to sheet
                    content.sheet(isPresented: binding, onDismiss: activeSession.removeClosedDialogHosts) {
                        coverContent
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { binding.wrappedValue }))
                    }
                    #endif
                }
            }
        } else {
            content
        }
    }
}
