import SwiftUI
import FyreBridge

/// Modifier for `navigationDestination(isPresented:destination:)`.
///
/// ```html
/// <VStack showDetail="false" style="navigationDestination(isPresented: attr(showDetail), destination: :detailView)">
///     <Group template="detailView">
///         <Text>Detail Content</Text>
///     </Group>
/// </VStack>
/// ```
///
/// SwiftUI's `navigationDestination(for:)` opens a view for a value of a type, which a page does not have: a
/// `<NavigationLink>` with a `value` only clicks.
struct NavigationDestinationModifier: @unchecked Sendable {
    let isPresented: NodeAttributeReference<Bool>
    let destination: ViewReference
}

extension NavigationDestinationModifier: RuntimeViewModifier {
    static var baseName: String { "navigationDestination" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        if syntax.argument(named: "for") != nil {
            throw ModifierParseError.closureNotSupported(
                modifier: "NavigationDestinationModifier",
                suggestion: "Use navigationDestination(isPresented: attr(name), destination: :view) instead."
            )
        }
        try syntax.validateArguments(allowedLabels: ["isPresented", "destination"], maxUnlabeled: 0, modifier: "NavigationDestinationModifier")
        guard let isPresentedArg = syntax.argument(named: "isPresented"),
              let isPresented = NodeAttributeReference<Bool>(syntax: isPresentedArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "isPresented")
        }
        guard let destinationArg = syntax.argument(named: "destination"),
              let destination = ViewReference(syntax: destinationArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "destination")
        }
        self.isPresented = isPresented
        self.destination = destination
    }

    func body(content _content: Content) -> some View {
        NavigationDestinationIsPresentedBody<Content>(isPresented: isPresented, destination: destination, content: _content)
    }
}

/// Helper view for isPresented-based navigation destination
private struct NavigationDestinationIsPresentedBody<Content: View>: View {
    let isPresented: NodeAttributeReference<Bool>
    let destination: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNearestStack) private var nearestStack
    @Environment(\.fyreStackOfColumns) private var stackOfColumns
    @Environment(\.fyreIsInColumn) private var isInColumn

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let activeNamespace = fyreNamespace ?? fyreContext.namespace
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession, let stackID = nearestStack?.id {
            content.onEveryChange(of: isPresented.value(on: activeNode), initial: true) { _, isPresented in
                guard isPresented else { return }
                activeSession.open(destination, of: activeNode, isPresented: self.isPresented, in: stackID)
            }
        } else if let activeNode, let activeSession {
            let boundContext = FyreRenderContext(
                session: activeSession,
                node: activeNode,
                namespace: activeNamespace,
                isFrozenSnapshot: frozen
            )
            // The view that it has opened stays open while another page covers it.
            let binding = isPresented.presentationBinding(node: activeNode, session: activeSession).readOnly(frozen)
            FyreStylePresentation(isPresented: binding, kind: .partOfPage) { binding, _ in
                FollowsTab(binding, of: activeSession, in: stackOfColumns ?? NativeStack()) { isShown, stack in
                    content.modifier(FindsStack(stack: stack)).navigationDestination(isPresented: isShown) {
                        destination
                            .modifier(FrozenPage(isFrozen: frozen))
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .opened(by: activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                            .environment(\.fyreIsInColumn, isInColumn)
                    }
                }
            }
        } else {
            content
        }
    }
}
