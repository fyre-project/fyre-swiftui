import SwiftUI
import FyreBridge

/// Confirmation dialog presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events.
///
/// ## Usage
/// ```html
/// <VStack style='confirmationDialog("Choose Option", isPresented: attr(showDialog), titleVisibility: .visible, actions: :dialogActions)'>
///     <Button template="dialogActions"><Text>Option 1</Text></Button>
/// </VStack>
/// ```
@MainActor
public enum ConfirmationDialogModifier: @unchecked Sendable {
    case titleIsPresentedActions(title: String, isPresented: NodeAttributeReference<Bool>, titleVisibility: Visibility, actions: ViewReference)
    case titleIsPresentedActionsMessage(title: String, isPresented: NodeAttributeReference<Bool>, titleVisibility: Visibility, actions: ViewReference, message: ViewReference)
}

extension ConfirmationDialogModifier: RuntimeViewModifier {
    public static var baseName: String { "confirmationDialog" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        var errors: [Error] = []

        do {
            try syntax.validateArguments(
                allowedLabels: ["isPresented", "titleVisibility", "actions", "message"],
                maxUnlabeled: 1,
                modifier: "ConfirmationDialogModifier"
            )
            guard let title = syntax.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ConfirmationDialogModifier", argument: "title")
            }
            guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ConfirmationDialogModifier", argument: "isPresented")
            }
            let titleVisibility: Visibility = try syntax.parseDefaultArgument(
                named: "titleVisibility",
                default: .automatic,
                modifier: "ConfirmationDialogModifier"
            )
            guard let actions = syntax.argument(named: "actions").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ConfirmationDialogModifier", argument: "actions")
            }
            if let messageArg = syntax.argument(named: "message") {
                guard let message = ViewReference(syntax: messageArg.expression) else {
                    throw ModifierParseError.invalidArgumentValue(modifier: "ConfirmationDialogModifier", argument: "message", reason: "expected template reference identifier")
                }
                self = .titleIsPresentedActionsMessage(
                    title: title,
                    isPresented: isPresented,
                    titleVisibility: titleVisibility,
                    actions: actions,
                    message: message
                )
                return
            }
            self = .titleIsPresentedActions(
                title: title,
                isPresented: isPresented,
                titleVisibility: titleVisibility,
                actions: actions
            )
            return
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "ConfirmationDialogModifier", errors: errors)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        ConfirmationDialogModifierBody(modifier: self, content: _content)
    }
}

private struct ConfirmationDialogModifierBody: View {
    let modifier: ConfirmationDialogModifier
    let content: ConfirmationDialogModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var activeNamespace: Namespace.ID? { fyreNamespace ?? fyreContext.namespace }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    private var isPresented: NodeAttributeReference<Bool> {
        switch modifier {
        case .titleIsPresentedActions(_, let isPresented, _, _), .titleIsPresentedActionsMessage(_, let isPresented, _, _, _): isPresented
        }
    }

    var body: some View {
        if let activeNode, let activeSession {
            let resolvedContext = fyreContext.isAttached
                ? fyreContext.withNode(activeNode).withFrozenSnapshot(false)
                : FyreRenderContext(session: activeSession, node: activeNode, namespace: activeNamespace, isFrozenSnapshot: false)
            let binding = effectiveFrozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
            let forms = { (slots: [ViewReference]) in
                FyreStyleContent(opener: activeNode, session: activeSession, isPresented: isPresented, slots: slots)
            }
            switch modifier {
            case .titleIsPresentedActions(let title, _, let titleVisibility, let actions):
                FyreStylePresentation(isPresented: binding, isAlert: true, formsInside: forms([actions])) { isPresented, _ in
                    content.confirmationDialog(
                        title,
                        isPresented: isPresented,
                        titleVisibility: titleVisibility
                    ) {
                        actions
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .fyreItemEnvironment()
                    }
                }
            case .titleIsPresentedActionsMessage(let title, _, let titleVisibility, let actions, let message):
                FyreStylePresentation(isPresented: binding, isAlert: true, formsInside: forms([actions, message])) { isPresented, _ in
                    content.confirmationDialog(
                        title,
                        isPresented: isPresented,
                        titleVisibility: titleVisibility
                    ) {
                        actions
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .fyreItemEnvironment()
                    } message: {
                        message
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreContext, resolvedContext)
                            .environment(\.fyreIsFrozenSnapshot, false)
                            .fyreItemEnvironment()
                    }
                }
            }
        } else {
            content
        }
    }
}
