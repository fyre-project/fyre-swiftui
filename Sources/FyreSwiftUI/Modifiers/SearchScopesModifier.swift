import SwiftUI
import FyreBridge

/// Modifier for adding search scope filtering to searchable views using unidirectional `attr(name)`
/// reads and upward `"change"` DOM events.
#if os(iOS) || os(macOS) || os(tvOS)
@MainActor
public enum SearchScopesModifier: @unchecked Sendable {
    /// searchScopes(attr(selection), scopes: :scopes)
    case searchScopes(selection: NodeAttributeReference<String>, scopes: ViewReference)

    /// searchScopes(attr(selection), activation: .onTextEntry, scopes: :scopes)
    @available(iOS 16.4, macOS 13.3, tvOS 16.4, *)
    case searchScopesWithActivation(selection: NodeAttributeReference<String>, activation: SearchScopeActivation, scopes: ViewReference)
}

extension SearchScopesModifier: RuntimeViewModifier {
    public static var baseName: String { "searchScopes" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["activation", "scopes"],
            maxUnlabeled: 1,
            modifier: "SearchScopesModifier"
        )

        // Parse selection binding (required, unlabeled positional argument 0)
        guard let selectionArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchScopesModifier", argument: "selection")
        }
        guard let selection = NodeAttributeReference<String>(syntax: selectionArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SearchScopesModifier",
                argument: "selection",
                reason: "expected an attr(name) reference"
            )
        }

        guard let scopesArg = syntax.argument(named: "scopes") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchScopesModifier", argument: "scopes")
        }
        guard let scopes = ViewReference(syntax: scopesArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SearchScopesModifier",
                argument: "scopes",
                reason: "expected a template slot identifier"
            )
        }

        if let activationArg = syntax.argument(named: "activation") {
            if #available(iOS 16.4, macOS 13.3, tvOS 16.4, *) {
                guard let activation = SearchScopeActivation(syntax: activationArg.expression) else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "SearchScopesModifier",
                        argument: "activation",
                        reason: "could not parse '\(activationArg.expression.boundedDescription())' as SearchScopeActivation"
                    )
                }
                self = .searchScopesWithActivation(selection: selection, activation: activation, scopes: scopes)
                return
            } else {
                throw ModifierParseError.noMatchingVariant(modifier: "SearchScopesModifier", errors: [])
            }
        }

        self = .searchScopes(selection: selection, scopes: scopes)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        SearchScopesModifierBody(modifier: self, content: _content)
    }
}

/// Internal view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct SearchScopesModifierBody: View {
    let modifier: SearchScopesModifier
    let content: SearchScopesModifier.Content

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
            case .searchScopes(let selection, let scopes):
                if #available(iOS 16.0, macOS 13.0, tvOS 16.4, *) {
                    let binding: Binding<String> = frozen
                        ? Binding(get: { activeNode.attributeValue(for: selection.attributeName) ?? "" }, set: { _ in })
                        : selection.changeBinding(node: activeNode, session: activeSession)
                    content.searchScopes(binding) {
                        scopes
                            .environment(\.fyreStackAxis, nil)
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                    }
                } else {
                    content
                }
            case .searchScopesWithActivation(let selection, let activation, let scopes):
                if #available(iOS 16.4, macOS 13.3, tvOS 16.4, *) {
                    let binding: Binding<String> = frozen
                        ? Binding(get: { activeNode.attributeValue(for: selection.attributeName) ?? "" }, set: { _ in })
                        : selection.changeBinding(node: activeNode, session: activeSession)
                    content.searchScopes(binding, activation: activation) {
                        scopes
                            .environment(\.fyreStackAxis, nil)
                            .environment(\.fyreContext, boundContext)
                            .environment(activeNode)
                            .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                    }
                } else {
                    content
                }
            }
        } else {
            content
        }
    }
}

// MARK: - SearchScopeActivation SyntaxConvertible

@available(iOS 16.4, macOS 13.3, tvOS 16.4, *)
extension SearchScopeActivation: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "SearchScopeActivation") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        #if !os(tvOS)
        case "onTextEntry":
            self = .onTextEntry
        case "onSearchPresentation":
            self = .onSearchPresentation
        #endif
        default:
            return nil
        }
    }
}
#endif
