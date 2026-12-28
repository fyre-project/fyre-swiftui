import SwiftUI

/// Puts the items of a template into the toolbar of a certain place. The only one is `.tabViewSidebar`, the sidebar of a `<TabView>` on iPad and
/// Apple Vision Pro.
///
/// ```vml
/// <TabView style="tabViewStyle(.sidebarAdaptable).contentToolbar(for: .tabViewSidebar, content: :tools)">
///     <Tab title="Photos" systemImage="photo"><Text>No photos yet</Text></Tab>
///     <ToolbarItem template="tools" placement="primaryAction"><Button>Edit</Button></ToolbarItem>
/// </TabView>
/// ```
@MainActor
enum ContentToolbarModifier: @unchecked Sendable {
    case contentToolbar(for: ContentToolbarPlacement, content: ViewReference)
}

extension ContentToolbarModifier: RuntimeViewModifier {
    static var baseName: String { "contentToolbar" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["for", "content"], maxUnlabeled: 0, modifier: "ContentToolbarModifier")
        guard let placement = syntax.argument(named: "for").flatMap({ ContentToolbarPlacement(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContentToolbarModifier", argument: "for")
        }
        guard let content = syntax.argument(named: "content").flatMap({ ViewReference(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContentToolbarModifier", argument: "content")
        }
        self = .contentToolbar(for: placement, content: content)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .contentToolbar(for: let placement, content: let toolbarContent):
            FyreContentToolbarModifierHost(
                content: _content,
                placement: placement,
                reference: toolbarContent.reference
            )
        }
    }
}

@MainActor
private struct FyreContentToolbarModifierHost<Content: View>: View {
    let content: Content
    let placement: ContentToolbarPlacement
    let reference: String?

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
        content
            .environment(\.fyreIsInToolbar, false)
            .contentToolbar(for: placement) {
                FyreToolbarContent(
                    reference: reference,
                    node: resolvedNode,
                    session: resolvedSession
                )
            }
            .environment(\.fyreIsInToolbar, true)
    }
}
