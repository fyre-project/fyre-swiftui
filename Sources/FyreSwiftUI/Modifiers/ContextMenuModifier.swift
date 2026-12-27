#if !os(watchOS)
import SwiftUI

/// Modifier for adding context menus to views.
/// Supports:
/// - `.contextMenu(menuItems: myMenu)` - basic context menu
/// - `.contextMenu(menuItems: myMenu, preview: myPreview)` - with custom preview
/// - `.contextMenu(menu: myMenu, primaryAction: opened)` - SwiftUI's `contextMenu(forSelectionType:menu:primaryAction:)`
///   of a list or a table. A page's selections are texts, so the client names the type. The event of `primaryAction:`
///   has the `selection`, the ids of the rows.
enum ContextMenuModifier: @unchecked Sendable {
    case menuItems(ViewReference)
    case menuItemsWithPreview(menuItems: ViewReference, preview: ViewReference)
    case selectionMenu(ViewReference, primaryAction: String?)
}

extension ContextMenuModifier: RuntimeViewModifier {
    static var baseName: String { "contextMenu" }

    init(syntax: ModifierCall) throws {
        #if !os(tvOS)
        if syntax.argument(named: "menu") != nil || syntax.argument(named: "primaryAction") != nil {
            try syntax.validateArguments(allowedLabels: ["menu", "primaryAction"], maxUnlabeled: 0, modifier: "ContextMenuModifier")
            guard let menu = syntax.argument(named: "menu").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContextMenuModifier", argument: "menu")
            }
            let primaryAction = try syntax.argument(named: "primaryAction").map {
                try FyreEventName($0, modifier: "ContextMenuModifier").rawValue
            }
            self = .selectionMenu(menu, primaryAction: primaryAction)
            return
        }
        #endif

        // Try .contextMenu(menuItems: myMenu, preview: myPreview)
        if syntax.argument(named: "preview") != nil {
            try syntax.validateArguments(allowedLabels: ["menuItems", "preview"], maxUnlabeled: 0, modifier: "ContextMenuModifier")
            guard let menuItems = syntax.argument(named: "menuItems").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContextMenuModifier", argument: "menuItems")
            }
            guard let preview = syntax.argument(named: "preview").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContextMenuModifier", argument: "preview")
            }
            self = .menuItemsWithPreview(menuItems: menuItems, preview: preview)
            return
        }

        // Try .contextMenu(menuItems: myMenu)
        if syntax.argument(named: "menuItems") != nil {
            try syntax.validateArguments(allowedLabels: ["menuItems"], maxUnlabeled: 0, modifier: "ContextMenuModifier")
            guard let menuItems = syntax.argument(named: "menuItems").flatMap({ ViewReference(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContextMenuModifier", argument: "menuItems")
            }
            self = .menuItems(menuItems)
            return
        }

        // Try .contextMenu(myMenu) - positional argument
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ContextMenuModifier")
        if let firstArg = syntax.unlabeledArgument(at: 0),
           let menuItems = ViewReference(syntax: firstArg.expression) {
            self = .menuItems(menuItems)
            return
        }

        throw ModifierParseError.noMatchingVariant(modifier: "ContextMenuModifier", errors: [])
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        ContextMenuModifierBody(modifier: self, content: _content)
    }
}

extension ContextMenuModifier: FyreElementModifier {
    static var tagNames: [String] { ["TableRow", "Tab", "TabSection"] }

    func problem(on tagName: String) -> (message: String, hint: String)? {
        #if os(tvOS)
        ("A <\(tagName)> has no context menu on Apple TV.", "Put it on an element inside of the <\(tagName)>.")
        #else
        switch self {
        case .selectionMenu:
            (
                "contextMenu(menu:) is for a whole <Table> or <List>, not for a <\(tagName)>.",
                "Write contextMenu(menuItems:) on the <\(tagName)>, or contextMenu(menu:) on the <Table> or <List>."
            )
        case .menuItemsWithPreview where tagName != "TableRow":
            ("A <\(tagName)> shows its context menu without a preview.", "Take out 'preview'.")
        case .menuItems, .menuItemsWithPreview:
            nil
        }
        #endif
    }
}

private struct ContextMenuModifierBody<Content: View>: View {
    let modifier: ContextMenuModifier
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    #if !os(tvOS)
    private let events = FyreEventSender(isFromUser: true)
    #endif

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

    var body: some View {
        switch modifier {
        case .menuItems(let menuItems):
            content.contextMenu {
                propagated(menuItems).fyreItemEnvironment()
            }
        case .menuItemsWithPreview(let menuItems, let preview):
            content.contextMenu(
                menuItems: { propagated(menuItems).fyreItemEnvironment() },
                preview: { propagated(preview) }
            )
        case .selectionMenu(let menu, let primaryAction):
            #if !os(tvOS)
            let send = events.send
            let list = activeNode
            content.contextMenu(forSelectionType: String.self) { _ in
                propagated(menu).fyreItemEnvironment()
            } primaryAction: { ids in
                if let primaryAction { send(primaryAction, ["selection": list?.inOrder(ids) ?? ids.sorted()]) }
            }
            #else
            content
            #endif
        }
    }
}
#endif
