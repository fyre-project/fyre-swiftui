import SwiftUI
import FyreBridge
import UniformTypeIdentifiers

/// Lets people drag an element. What they drag is a text, an address or a picture of the app.
///
/// ```vml
/// <Text style="draggable('Milk')">Milk</Text>
/// <Text style="draggable(URL(string: '/recipes/bread'))">Bread</Text>
/// <Text style="draggable(Image('map'))">The way to the shop</Text>
///
/// <!-- With something else under the finger -->
/// <Text style="draggable('Butter', preview: :dragged)">
///     Butter
///     <Label template="dragged" systemImage="cart">Butter</Label>
/// </Text>
/// ```
///
/// `draggable(containerItemID: "a")` is one item of a `dragContainer()`, which people drag by its id. On an iPhone, iPad and Apple Vision Pro, that
/// needs version 27.
#if os(iOS) || os(macOS) || os(visionOS)
enum DraggableModifier: @unchecked Sendable {
    case draggable(payload: FyreTransferPayload, preview: ViewReference?)
    /// One item of a `dragContainer`, from OS 27.
    case containerItem(id: String, namespace: String?)
}

extension DraggableModifier: RuntimeViewModifier {
    static var baseName: String { "draggable" }

    init(syntax: ModifierCall) throws {
        if syntax.argument(named: "containerItemID") != nil {
            self = try Self.containerItem(syntax)
            return
        }
        try syntax.validateArguments(allowedLabels: ["preview"], maxUnlabeled: 1, modifier: "DraggableModifier")
        let payload = try syntax.payload(modifier: "DraggableModifier")
        let preview: ViewReference? = try syntax.parseOptionalArgument(named: "preview", modifier: "DraggableModifier")
        self = .draggable(payload: payload, preview: preview)
    }

    private static func containerItem(_ syntax: ModifierCall) throws -> Self {
        let modifier = "DraggableModifier"
        try syntax.validateArguments(allowedLabels: ["containerItemID", "containerNamespace"], modifier: modifier)
        guard #available(iOS 27.0, visionOS 27.0, *) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "containerItemID", reason: "needs iOS 27 or visionOS 27"
            )
        }
        guard let id: String = try syntax.parseOptionalArgument(named: "containerItemID", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "containerItemID")
        }
        return .containerItem(id: id, namespace: try syntax.namespaceName("containerNamespace", modifier: modifier))
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        DraggableModifierBody(modifier: self, content: _content)
    }
}

extension DraggableModifier: FyreElementModifier {
    static var tagNames: [String] { ["TableRow", "Tab", "TabSection"] }

    func problem(on tagName: String) -> (message: String, hint: String)? {
        switch self {
        case .draggable(_, nil): nil
        case .draggable: ("A <\(tagName)> cannot be dragged with a preview.", "Take out 'preview'.")
        case .containerItem:
            ("A <\(tagName)> cannot be an item of a dragContainer().", "Write draggable with a text, an address or a picture.")
        }
    }
}

struct DraggableModifierBody<Content: View>: View {
    let modifier: DraggableModifier
    /// Whether the page has written `onDrag`.
    var usesItemProvider = false
    let content: Content

    @Environment(\.namespaces) private var namespaces
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var page: FyreRenderContext { FyreRenderContext(session: activeSession, node: activeNode) }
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
        switch modifier {
        case .draggable(let payload, let preview?) where usesItemProvider:
            content.onDrag { payload.itemProvider(in: page) ?? NSItemProvider() } preview: { propagated(preview) }
        case .draggable(let payload, nil) where usesItemProvider:
            content.onDrag { payload.itemProvider(in: page) ?? NSItemProvider() }
        case .draggable(.text(let text), let preview):
            dragged(text, preview: preview)
        case .draggable(.address(let address), let preview):
            if let url = page.url(address.text, as: .link) { dragged(url, preview: preview) } else { content }
        case .draggable(.image(let image), let preview):
            dragged(image, preview: preview)
        case .containerItem(let id, let namespace):
            if #available(iOS 27.0, visionOS 27.0, *) {
                content.draggable(containerItemID: id, containerNamespace: namespace.flatMap { namespaces[$0] })
            } else {
                content
            }
        }
    }
}
#endif
