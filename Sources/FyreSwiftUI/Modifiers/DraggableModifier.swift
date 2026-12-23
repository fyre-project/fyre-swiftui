import SwiftUI
import FyreBridge
import UniformTypeIdentifiers

/// Lets people drag an element. What they drag is a text, an address or a picture.
///
/// ```html
/// <Text style='draggable("item-1")'>A text</Text>
/// <Text style='draggable(URL(string: "https://fyre.dev"))'>An address</Text>
/// <Text style='draggable(Image("map"))'>A picture of the app</Text>
///
/// <!-- One item of a dragContainer(), dragged by its id -->
/// <Text style='draggable(containerItemID: "a")'>Drag me</Text>
///
/// <Text style='draggable("item-1", preview: :dragPreview)'>
///   Drag me
///   <Text template="dragPreview">Dragging</Text>
/// </Text>
/// ```
#if os(iOS) || os(macOS) || os(visionOS)
public enum DraggableModifier: @unchecked Sendable {
    case draggable(payload: Payload, preview: ViewReference?)
    /// One item of a `dragContainer`, from OS 27.
    case containerItem(id: String, namespace: String?)

    public enum Payload: Sendable {
        case text(String)
        case address(URL)
        case image(SwiftUI.Image)
    }
}

extension DraggableModifier.Payload: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let text = String(syntax: syntax) {
            self = .text(text)
        } else if let address = URL(syntax: syntax) {
            self = .address(address)
        } else if let image = SwiftUI.Image(syntax: syntax) {
            self = .image(image)
        } else {
            return nil
        }
    }
}

extension DraggableModifier: RuntimeViewModifier {
    public static var baseName: String { "draggable" }

    public init(syntax: ModifierCall) throws {
        if syntax.argument(named: "containerItemID") != nil {
            self = try Self.containerItem(syntax)
            return
        }
        try syntax.validateArguments(allowedLabels: ["preview"], maxUnlabeled: 1, modifier: "DraggableModifier")
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DraggableModifier", argument: "payload")
        }
        guard let payload = Payload(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "DraggableModifier",
                argument: "payload",
                reason: "expected a text, URL(string: \"https://…\") or Image(…)"
            )
        }
        let preview: ViewReference? = try syntax.parseOptionalArgument(named: "preview", modifier: "DraggableModifier")
        self = .draggable(payload: payload, preview: preview)
    }

    private static func containerItem(_ syntax: ModifierCall) throws -> Self {
        let modifier = "DraggableModifier"
        try syntax.validateArguments(allowedLabels: ["containerItemID", "containerNamespace"], modifier: modifier)
        guard #available(iOS 27.0, macOS 26.0, visionOS 27.0, *) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "containerItemID", reason: "needs iOS 27, macOS 26 or visionOS 27"
            )
        }
        guard let id: String = try syntax.parseOptionalArgument(named: "containerItemID", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "containerItemID")
        }
        return .containerItem(id: id, namespace: try syntax.namespaceName("containerNamespace", modifier: modifier))
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        DraggableModifierBody(modifier: self, content: _content)
    }
}

private struct DraggableModifierBody<Content: View>: View {
    let modifier: DraggableModifier
    let content: Content

    @Environment(\.namespaces) private var namespaces
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var activeNamespace: Namespace.ID? { fyreNamespace ?? fyreContext.namespace }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    @ViewBuilder
    private func propagated(_ viewRef: ViewReference) -> some View {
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

    @ViewBuilder
    private func dragged(_ payload: some Transferable, preview: ViewReference?) -> some View {
        if let preview {
            content.draggable(payload) {
                propagated(preview)
            }
        } else {
            content.draggable(payload)
        }
    }

    var body: some View {
        if effectiveFrozen {
            content
        } else {
            switch modifier {
            case .draggable(.text(let text), let preview):
                dragged(text, preview: preview)
            case .draggable(.address(let address), let preview):
                dragged(address, preview: preview)
            case .draggable(.image(let image), let preview):
                dragged(image, preview: preview)
            case .containerItem(let id, let namespace):
                if #available(iOS 27.0, macOS 26.0, visionOS 27.0, *) {
                    content.draggable(containerItemID: id, containerNamespace: namespace.flatMap { namespaces[$0] })
                } else {
                    content
                }
            }
        }
    }
}
#endif
