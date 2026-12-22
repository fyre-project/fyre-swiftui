import SwiftUI
import FyreBridge

/// Popover presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events.
///
/// ## Usage
/// ```html
/// <Button style='popover(isPresented: attr(showPopover), content: :popoverContent)'>
///     <Text template="label">Show Popover</Text>
///     <Text template="popoverContent">Popover Content</Text>
/// </Button>
/// ```
@MainActor
public enum PopoverModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, content: ViewReference)
}

extension PopoverModifier: RuntimeViewModifier {
    public static var baseName: String { "popover" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "content"],
            maxUnlabeled: 0,
            modifier: "PopoverModifier"
        )
        guard let isPresentedArg = syntax.argument(named: "isPresented") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PopoverModifier", argument: "isPresented")
        }
        guard let isPresented = NodeAttributeReference<Bool>(syntax: isPresentedArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PopoverModifier",
                argument: "isPresented",
                reason: "expected an attr(name) reference"
            )
        }
        guard let contentArg = syntax.argument(named: "content") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PopoverModifier", argument: "content")
        }
        guard let content = ViewReference(syntax: contentArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PopoverModifier",
                argument: "content",
                reason: "expected a template slot identifier"
            )
        }
        self = .isPresented(isPresented: isPresented, content: content)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        PopoverModifierBody(modifier: self, content: _content)
    }
}

private struct PopoverModifierBody: View {
    let modifier: PopoverModifier
    let content: PopoverModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let activeNamespace = fyreNamespace ?? fyreContext.namespace
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let boundContext = FyreRenderContext(
                session: activeSession,
                node: activeNode,
                namespace: activeNamespace,
                isFrozenSnapshot: frozen
            )
            switch modifier {
            case .isPresented(let isPresented, let popoverContent):
                let binding = frozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                FyreStylePresentation(isPresented: binding) { binding in
                    #if os(tvOS) || os(watchOS)
                    content.sheet(isPresented: binding, onDismiss: activeSession.removeClosedDialogHosts) {
                        popoverContent
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { binding.wrappedValue }))
                    }
                    #else
                    content.popover(isPresented: binding) {
                        popoverContent
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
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
