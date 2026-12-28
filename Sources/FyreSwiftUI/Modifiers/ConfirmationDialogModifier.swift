import SwiftUI
import FyreBridge

/// Lets people choose what happens, while the attribute is true. When the dialog closes, the page hears `dismiss`, and writes the attribute.
///
/// ```vml
/// <VStack asking="false" style="confirmationDialog('Delete this photo?', isPresented: attr(asking), titleVisibility: .visible, actions: :choices, message: :reason)">
///     <Image systemName="photo" />
///     <Button template="choices" role="destructive">Delete</Button>
///     <Text template="reason">Nobody can bring it back.</Text>
/// </VStack>
/// ```
///
/// `titleVisibility` and `message` can be left out.
@MainActor
enum ConfirmationDialogModifier: @unchecked Sendable {
    case titleIsPresentedActions(title: String, isPresented: NodeAttributeReference<Bool>, titleVisibility: Visibility, actions: ViewReference)
    case titleIsPresentedActionsMessage(title: String, isPresented: NodeAttributeReference<Bool>, titleVisibility: Visibility, actions: ViewReference, message: ViewReference)
}

extension ConfirmationDialogModifier: RuntimeViewModifier {
    static var baseName: String { "confirmationDialog" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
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
    func body(content _content: Content) -> some View {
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
                FyreStylePresentation(isPresented: binding, kind: .alert, formsInside: forms([actions])) { isPresented, _ in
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
                FyreStylePresentation(isPresented: binding, kind: .alert, formsInside: forms([actions, message])) { isPresented, _ in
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
