import SwiftUI
import FyreBridge

#if !os(tvOS) && !os(watchOS)

/// Shows the content of a template in a popover, while the attribute is true. When it closes, the page hears `dismiss`, and writes the attribute.
///
/// ```vml
/// <Button showsHelp="false" style="popover(isPresented: attr(showsHelp), arrowEdge: .bottom, content: :help)">
///     What is this?
///     <Text template="help" style="padding()">The number is on your bill.</Text>
/// </Button>
/// ```
///
/// `arrowEdge` and `attachmentAnchor`, such as `.point(.top)`, say where it is. Both can be left out.
@MainActor
enum PopoverModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, anchor: PopoverAttachmentAnchor, arrowEdge: Edge?, content: ViewReference)
}

extension PopoverModifier: RuntimeViewModifier {
    static var baseName: String { "popover" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "attachmentAnchor", "arrowEdge", "content"],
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
        var anchor = PopoverAttachmentAnchor.rect(.bounds)
        if let argument = syntax.argument(named: "attachmentAnchor") {
            guard let written = PopoverAttachmentAnchor(syntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "PopoverModifier",
                    argument: "attachmentAnchor",
                    reason: "expected .rect(.bounds), .rect(.rect(CGRect(x:y:width:height:))) or .point(.top)"
                )
            }
            anchor = written
        }
        var arrowEdge: Edge?
        if let argument = syntax.argument(named: "arrowEdge") {
            guard let edge = Edge?(syntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "PopoverModifier", argument: "arrowEdge", reason: "expected top, bottom, leading or trailing"
                )
            }
            arrowEdge = edge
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
        self = .isPresented(isPresented: isPresented, anchor: anchor, arrowEdge: arrowEdge, content: content)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        PopoverModifierBody(modifier: self, content: _content)
    }
}

extension PopoverModifier: FyreElementModifier {
    static var tagNames: [String] { ["Tab", "TabSection"] }
}

private struct PopoverModifierBody: View {
    let modifier: PopoverModifier
    let content: PopoverModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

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
            case .isPresented(let isPresented, let anchor, let arrowEdge, let popoverContent):
                let binding = frozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                // A narrow window shows it as a sheet.
                let forms = FyreStyleContent(
                    opener: activeNode, session: activeSession, isPresented: isPresented, slots: [popoverContent],
                    isSheet: horizontalSizeClass == .compact
                )
                FyreStylePresentation(isPresented: binding, formsInside: forms) { binding, state in
                    content.popover(isPresented: binding, attachmentAnchor: anchor, arrowEdge: arrowEdge) {
                        popoverContent
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .opened(by: activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .modifier(FyreDialogPresenter(session: activeSession, openedBy: activeNode, isOpen: { isPresented.value(on: activeNode) && !state.isClosedByUser }))
                    }
                }
            }
        } else {
            content
        }
    }
}

extension PopoverAttachmentAnchor: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .call(let call) = syntax, call.arguments.count == 1, let argument = call.unlabeledArgument(at: 0) else {
            return nil
        }
        switch call.callee.memberName(allowingBase: "PopoverAttachmentAnchor") {
        case "point":
            guard let point = UnitPoint(syntax: argument.expression) else { return nil }
            self = .point(point)
        case "rect":
            if argument.expression.memberName(allowingBase: "Anchor.Source") == "bounds" {
                self = .rect(.bounds)
            } else {
                guard case .call(let source) = argument.expression, source.callee.memberName(allowingBase: "Anchor.Source") == "rect",
                      source.arguments.count == 1, let written = source.unlabeledArgument(at: 0),
                      let rect = CGRect(syntax: written.expression) else { return nil }
                self = .rect(.rect(rect))
            }
        default:
            return nil
        }
    }
}
#endif
