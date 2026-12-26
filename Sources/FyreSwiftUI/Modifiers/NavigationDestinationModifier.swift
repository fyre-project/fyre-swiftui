import SwiftUI
import FyreBridge

/// Modifier for associating destination views with navigation values.
///
/// ## Usage with String values
/// ```html
/// <list modifiers="navigationDestination(for: String.self, destination: itemDetail)">
///     <navigationlink value="item1">
///         <text template="label">Item 1</text>
///     </navigationlink>
///     <group template="itemDetail">
///         <text>Detail view</text>
///     </group>
/// </list>
/// ```
///
/// ## Usage with isPresented attribute read
/// ```html
/// <VStack
///     showDetail="false"
///     style="navigationDestination(isPresented: attr(showDetail), destination: :detailView)"
/// >
///     <Group template="detailView">
///         <Text>Detail Content</Text>
///     </Group>
/// </VStack>
/// ```
enum NavigationDestinationModifier: @unchecked Sendable {
    /// Value-based navigation destination (for use with NavigationLink value="...")
    case forValue(identifier: String, destination: ViewReference)
    /// Boolean attribute-driven navigation destination
    case isPresented(NodeAttributeReference<Bool>, destination: ViewReference)
}

extension NavigationDestinationModifier: RuntimeViewModifier {
    static var baseName: String { "navigationDestination" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        var errors: [Error] = []

        // Try parsing .navigationDestination(isPresented: attr(showDetail), destination: :detailView)
        do {
            try syntax.validateArguments(allowedLabels: ["isPresented", "destination"], maxUnlabeled: 0, modifier: "NavigationDestinationModifier")
            guard let isPresentedArg = syntax.argument(named: "isPresented"),
                  let isPresented = NodeAttributeReference<Bool>(syntax: isPresentedArg.expression) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "isPresented")
            }
            guard let destinationArg = syntax.argument(named: "destination"),
                  let destination = ViewReference(syntax: destinationArg.expression) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "destination")
            }
            self = .isPresented(isPresented, destination: destination)
            return
        } catch {
            errors.append(error)
        }

        // Try parsing .navigationDestination(for: String.self, destination: itemDetail)
        // or .navigationDestination(for: item, destination: itemDetail)
        do {
            try syntax.validateArguments(allowedLabels: ["for", "destination"], maxUnlabeled: 0, modifier: "NavigationDestinationModifier")
            guard let forArg = syntax.argument(named: "for") else {
                throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "for")
            }
            guard let destinationArg = syntax.argument(named: "destination"),
                  let destination = ViewReference(syntax: destinationArg.expression) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "NavigationDestinationModifier", argument: "destination")
            }

            if let identifier = forArg.expression.identifierName {
                self = .forValue(identifier: identifier, destination: destination)
                return
            }

            if case .member(let base, "self") = forArg.expression,
               let typeName = base?.identifierName,
               typeName == "String" {
                self = .forValue(identifier: typeName, destination: destination)
                return
            }

            throw ModifierParseError.invalidArgumentValue(
                modifier: "NavigationDestinationModifier",
                argument: "for",
                reason: "expected String.self or an identifier"
            )
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "NavigationDestinationModifier", errors: errors)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .forValue(let identifier, let destination):
            NavigationDestinationForValueBody<Content>(
                identifier: identifier,
                destination: destination,
                content: _content
            )
        case .isPresented(let isPresented, let destination):
            NavigationDestinationIsPresentedBody<Content>(
                isPresented: isPresented,
                destination: destination,
                content: _content
            )
        }
    }
}

/// Helper view for value-based navigation destination
private struct NavigationDestinationForValueBody<Content: View>: View {
    let identifier: String
    let destination: ViewReference
    let content: Content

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
            // Use String as the navigation value type
            content.navigationDestination(for: String.self) { value in
                // Set the navigation value on the destination's environment
                destination
                    .modifier(FrozenPage(isFrozen: frozen))
                    .environment(\.navigationValue, value)
                    .environment(\.fyreContext, boundContext)
                    .environment(activeNode)
                    .environment(\.fyreOpener, activeNode)
                    .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
            }
        } else {
            content
        }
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
                FollowsTab(binding, in: stackOfColumns ?? NativeStack()) { isShown, stack in
                    content.modifier(FindsStack(stack: stack)).navigationDestination(isPresented: isShown) {
                        destination
                            .modifier(FrozenPage(isFrozen: frozen))
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .environment(\.fyreOpener, activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                    }
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Navigation Value Environment Key

private struct NavigationValueKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The current navigation value passed from a NavigationLink
    var navigationValue: String? {
        get { self[NavigationValueKey.self] }
        set { self[NavigationValueKey.self] = newValue }
    }
}
