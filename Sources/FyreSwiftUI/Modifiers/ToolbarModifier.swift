import SwiftUI
/// Puts the content of a template into the toolbar: `<ToolbarItem>`, `<ToolbarItemGroup>`, `<ToolbarTitleMenu>` and other views.
///
/// ```vml
/// <NavigationStack>
///     <List style="toolbar(content: :tools)">
///         <Text>Milk</Text>
///         <ToolbarItem template="tools" placement="primaryAction">
///             <Button>Edit</Button>
///         </ToolbarItem>
///     </List>
/// </NavigationStack>
/// ```
///
/// With `toolbar(id: 'list', content: :tools)`, people can arrange the items on a Mac and an iPad. `toolbar(removing: .sidebarToggle)` takes away
/// what the system has put there: `.sidebarToggle`, `.title` or `.search`.
@MainActor
enum ToolbarModifier: @unchecked Sendable {
    case content(content: ViewReference)
    case customizable(id: String, content: ViewReference)
    case removing(ToolbarDefaultItemKind?)
    #if os(visionOS)
    case visibility(Visibility, bar: ToolbarPlacement)
    #endif
}

extension ToolbarModifier: RuntimeViewModifier {
    static var baseName: String { "toolbar" }

    init(syntax: ModifierCall) throws {
        if let removingArg = syntax.argument(named: "removing") {
            try syntax.validateArguments(allowedLabels: ["removing"], maxUnlabeled: 0, modifier: "ToolbarModifier")
            guard let kind = ToolbarDefaultItemKind?(syntax: removingArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ToolbarModifier", argument: "removing", reason: "expected sidebarToggle, title or search"
                )
            }
            self = .removing(kind)
            return
        }

        #if os(visionOS)
        if let barArg = syntax.argument(named: "for") {
            try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: "ToolbarModifier")
            guard let visibility = syntax.unlabeledArgument(at: 0).flatMap({ Visibility(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ToolbarModifier", argument: "visibility")
            }
            guard let bar = ToolbarPlacement(syntax: barArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ToolbarModifier", argument: "for", reason: "expected a toolbar placement"
                )
            }
            self = .visibility(visibility, bar: bar)
            return
        }
        #endif

        if let idArg = syntax.argument(named: "id") {
            try syntax.validateArguments(
                allowedLabels: ["id", "content"],
                maxUnlabeled: 0,
                modifier: "ToolbarModifier"
            )
            guard let id = String(syntax: idArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ToolbarModifier",
                    argument: "id",
                    reason: "expected a String literal"
                )
            }
            guard let contentArg = syntax.argument(named: "content") else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ToolbarModifier", argument: "content")
            }
            guard let content = ViewReference(syntax: contentArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ToolbarModifier",
                    argument: "content",
                    reason: "expected a template slot identifier"
                )
            }
            self = .customizable(id: id, content: content)
            return
        }

        if let contentArg = syntax.argument(named: "content") {
            try syntax.validateArguments(
                allowedLabels: ["content"],
                maxUnlabeled: 0,
                modifier: "ToolbarModifier"
            )
            guard let content = ViewReference(syntax: contentArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "ToolbarModifier",
                    argument: "content",
                    reason: "expected a template slot identifier"
                )
            }
            self = .content(content: content)
            return
        }

        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "ToolbarModifier"
        )
        guard let contentArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ToolbarModifier", argument: "content")
        }
        guard let content = ViewReference(syntax: contentArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "ToolbarModifier",
                argument: "content",
                reason: "expected a template slot identifier"
            )
        }
        self = .content(content: content)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .content(let toolbarContent):
            FyreToolbarModifierHost(
                content: _content,
                reference: toolbarContent.reference,
                toolbarID: nil
            )
        case .customizable(let id, let toolbarContent):
            FyreToolbarModifierHost(
                content: _content,
                reference: toolbarContent.reference,
                toolbarID: id
            )
        case .removing(let kind):
            _content.toolbar(removing: kind)
        #if os(visionOS)
        case .visibility(let visibility, let bar):
            _content.toolbar(visibility, for: bar)
        #endif
        }
    }
}

@MainActor
private struct FyreToolbarModifierHost<Content: View>: View {
    let content: Content
    let reference: String?
    let toolbarID: String?

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    private var resolvedNode: FyreNode? {
        node ?? fyreContext.node
    }

    private var resolvedSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    var body: some View {
        withToolbar.environment(\.fyreIsInToolbar, true)
    }

    @ViewBuilder
    private var withToolbar: some View {
        let content = content.environment(\.fyreIsInToolbar, false)
        if let toolbarID {
            content.toolbar(id: toolbarID) {
                FyreCustomizableToolbarContent(
                    reference: reference,
                    node: resolvedNode,
                    session: resolvedSession
                )
            }
        } else {
            content.toolbar {
                FyreToolbarContent(
                    reference: reference,
                    node: resolvedNode,
                    session: resolvedSession
                )
            }
        }
    }
}
