import SwiftUI
import FyreBridge

/// Sheet presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events. `onDismiss:` names
/// an event for when the sheet has gone, also if the page has closed it.
@MainActor
enum SheetModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, content: ViewReference, onDismiss: String?)
}

extension SheetModifier: RuntimeViewModifier {
    static var baseName: String { "sheet" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "content", "onDismiss"],
            maxUnlabeled: 0,
            modifier: "SheetModifier"
        )
        guard let isPresentedArg = syntax.argument(named: "isPresented") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SheetModifier", argument: "isPresented")
        }
        guard let isPresented = NodeAttributeReference<Bool>(syntax: isPresentedArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SheetModifier",
                argument: "isPresented",
                reason: "expected an attr(name) reference"
            )
        }
        guard let contentArg = syntax.argument(named: "content") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SheetModifier", argument: "content")
        }
        guard let content = ViewReference(syntax: contentArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SheetModifier",
                argument: "content",
                reason: "expected a template slot identifier"
            )
        }
        let onDismiss = try syntax.argument(named: "onDismiss").map { try FyreEventName($0, modifier: "SheetModifier").rawValue }
        self = .isPresented(isPresented: isPresented, content: content, onDismiss: onDismiss)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        SheetModifierBody(modifier: self, content: _content)
    }
}

private struct SheetModifierBody: View {
    let modifier: SheetModifier
    let content: SheetModifier.Content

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
            case .isPresented(let isPresented, let sheetContent, let onDismiss):
                let binding = frozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                let forms = FyreStyleContent(opener: activeNode, session: activeSession, isPresented: isPresented, slots: [sheetContent], isSheet: true)
                FyreStylePresentation(isPresented: binding, formsInside: forms) { binding, state in
                    content.sheet(isPresented: binding, onDismiss: {
                        activeSession.sheetDidClose(of: activeNode, as: onDismiss, isFrozen: frozen)
                    }, content: {
                        SwiftUI.VStack { sheetContent }
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .environment(\.fyreOpener, activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { isPresented.value(on: activeNode) && !state.isClosedByUser }))
                    })
                }
            }
        } else {
            content
        }
    }
}
