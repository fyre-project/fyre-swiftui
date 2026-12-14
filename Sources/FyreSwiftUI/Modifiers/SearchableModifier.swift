import Foundation
import SwiftUI
import FyreBridge

/// Modifier for adding search functionality to views using unidirectional `attr(name)` reads
/// and upward `"input"` / `"change"` DOM events.
/// Supports:
/// - `.searchable(text: attr(searchText))`
/// - `.searchable(text: attr(searchText), prompt: "Search...")`
/// - `.searchable(text: attr(searchText), placement: .sidebar)`
/// - `.searchable(text: attr(searchText), tokens: attr(searchTokens), token: :tokenTemplate)`
/// - `.searchable(text: attr(searchText), tokens: attr(searchTokens), suggestedTokens: attr(suggestions), token: :tokenTemplate)`
public enum SearchableModifier: @unchecked Sendable {
    case searchable(text: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?)
    case searchableWithTokens(text: NodeAttributeReference<String>, tokens: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?, token: ViewReference)
    case searchableWithSuggestedTokens(text: NodeAttributeReference<String>, tokens: NodeAttributeReference<String>, suggestedTokens: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?, token: ViewReference)
}

extension SearchableModifier: RuntimeViewModifier {
    public static var baseName: String { "searchable" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["text", "placement", "prompt", "tokens", "suggestedTokens", "token"],
            maxUnlabeled: 0,
            modifier: "SearchableModifier"
        )

        guard let textArg = syntax.argument(named: "text"),
              let text = NodeAttributeReference<String>(syntax: textArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchableModifier", argument: "text")
        }

        let placement: SearchFieldPlacement = try syntax.parseDefaultArgument(
            named: "placement",
            default: .automatic,
            modifier: "SearchableModifier"
        )
        let prompt: String? = try syntax.parseOptionalArgument(named: "prompt", modifier: "SearchableModifier")

        if let tokensArg = syntax.argument(named: "tokens") {
            guard let tokens = NodeAttributeReference<String>(syntax: tokensArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(modifier: "SearchableModifier", argument: "tokens", reason: "expected attr(name)")
            }
            guard let tokenArg = syntax.argument(named: "token"),
                  let token = ViewReference(syntax: tokenArg.expression) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "SearchableModifier", argument: "token")
            }
            if let suggestedTokensArg = syntax.argument(named: "suggestedTokens") {
                guard let suggestedTokens = NodeAttributeReference<String>(syntax: suggestedTokensArg.expression) else {
                    throw ModifierParseError.invalidArgumentValue(modifier: "SearchableModifier", argument: "suggestedTokens", reason: "expected attr(name)")
                }
                self = .searchableWithSuggestedTokens(text: text, tokens: tokens, suggestedTokens: suggestedTokens, placement: placement, prompt: prompt, token: token)
                return
            }
            self = .searchableWithTokens(text: text, tokens: tokens, placement: placement, prompt: prompt, token: token)
            return
        }

        if syntax.argument(named: "token") != nil || syntax.argument(named: "suggestedTokens") != nil {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchableModifier", argument: "tokens")
        }

        self = .searchable(text: text, placement: placement, prompt: prompt)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .searchable(let text, let placement, let prompt):
            SearchableModifierBody(text: text, placement: placement, prompt: prompt, content: _content)
        case .searchableWithTokens(let text, let tokens, let placement, let prompt, let token):
            SearchableWithTokensModifierBody(text: text, tokens: tokens, suggestedTokens: nil, placement: placement, prompt: prompt, tokenTemplate: token, content: _content)
        case .searchableWithSuggestedTokens(let text, let tokens, let suggestedTokens, let placement, let prompt, let token):
            SearchableWithTokensModifierBody(text: text, tokens: tokens, suggestedTokens: suggestedTokens, placement: placement, prompt: prompt, tokenTemplate: token, content: _content)
        }
    }
}

@MainActor
private enum SearchableBindingSupport {
    static let jsonEncoder = JSONEncoder()
    static let jsonDecoder = JSONDecoder()

    static func textBinding(
        for reference: NodeAttributeReference<String>,
        node: FyreNode,
        session: FyreTabSession,
        frozen: Bool
    ) -> Binding<String> {
        let _ = node.attributes[reference.attributeName]
        if frozen {
            let attributeName = reference.attributeName
            return Binding(
                get: { node.attributeValue(for: attributeName) ?? "" },
                set: { _ in }
            )
        }
        return reference.inputBinding(node: node, session: session)
    }
}

/// Helper view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct SearchableModifierBody<Content: View>: View {
    let text: NodeAttributeReference<String>
    let placement: SearchFieldPlacement
    let prompt: String?
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let textBinding = SearchableBindingSupport.textBinding(
                for: text,
                node: activeNode,
                session: activeSession,
                frozen: frozen
            )
            if let prompt {
                content.searchable(text: textBinding, placement: placement, prompt: prompt)
            } else {
                content.searchable(text: textBinding, placement: placement)
            }
        } else {
            content
        }
    }
}

/// A token parsed from JSON for search tokens.
struct SearchToken: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let label: String
}

private struct SearchTokenKey: EnvironmentKey {
    static let defaultValue: SearchToken? = nil
}

extension EnvironmentValues {
    var searchToken: SearchToken? {
        get { self[SearchTokenKey.self] }
        set { self[SearchTokenKey.self] = newValue }
    }
}

/// Helper view for `searchable` with tokens.
private struct SearchableWithTokensModifierBody<Content: View>: View {
    let text: NodeAttributeReference<String>
    let tokens: NodeAttributeReference<String>
    let suggestedTokens: NodeAttributeReference<String>?
    let placement: SearchFieldPlacement
    let prompt: String?
    let tokenTemplate: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private func parseTokensBinding(
        _ reference: NodeAttributeReference<String>,
        node: FyreNode,
        session: FyreTabSession,
        frozen: Bool
    ) -> Binding<[SearchToken]> {
        let _ = node.attributes[reference.attributeName]
        let attributeName = reference.attributeName
        return Binding(
            get: {
                guard let jsonString = node.attributeValue(for: attributeName),
                      let data = jsonString.data(using: .utf8),
                      let decoded = try? SearchableBindingSupport.jsonDecoder.decode([SearchToken].self, from: data) else {
                    return []
                }
                return decoded
            },
            set: { newValue in
                guard !frozen else { return }
                guard let data = try? SearchableBindingSupport.jsonEncoder.encode(newValue),
                      let jsonString = String(data: data, encoding: .utf8) else {
                    return
                }
                guard node.attributeValue(for: attributeName) != jsonString else {
                    return
                }
                let detailJSON = NodeAttributeReference<String>.encodeRawJSONEventDetail(
                    attribute: attributeName,
                    rawJSON: jsonString
                )
                session.dispatchCustomEvent(
                    node.id,
                    name: "change",
                    detailJSON: detailJSON
                )
            }
        )
    }

    @ViewBuilder
    private func renderToken(
        _ token: SearchToken,
        node: FyreNode,
        session: FyreTabSession,
        namespace: Namespace.ID?
    ) -> some View {
        let boundContext = FyreRenderContext(
            session: session,
            node: node,
            namespace: namespace,
            isFrozenSnapshot: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        )
        if let templateName = tokenTemplate.reference, node.hasTemplate(templateName) {
            tokenTemplate
                .environment(\.searchToken, token)
                .environment(\.fyreStackAxis, nil)
                .environment(\.fyreContext, boundContext)
                .environment(node)
                .fyreSessionEnvironment(session, namespace: namespace)
        } else {
            SwiftUI.Text(token.label)
        }
    }

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let activeNamespace = fyreNamespace ?? fyreContext.namespace
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let textBinding = SearchableBindingSupport.textBinding(
                for: text,
                node: activeNode,
                session: activeSession,
                frozen: frozen
            )
            #if !os(tvOS) && !os(watchOS)
            let tokensBinding = parseTokensBinding(tokens, node: activeNode, session: activeSession, frozen: frozen)

            if let suggestedTokens {
                let suggestedBinding = parseTokensBinding(suggestedTokens, node: activeNode, session: activeSession, frozen: frozen)

                if let prompt {
                    content.searchable(
                        text: textBinding,
                        tokens: tokensBinding,
                        suggestedTokens: suggestedBinding,
                        placement: placement,
                        prompt: prompt
                    ) { token in
                        renderToken(token, node: activeNode, session: activeSession, namespace: activeNamespace)
                    }
                } else {
                    content.searchable(
                        text: textBinding,
                        tokens: tokensBinding,
                        suggestedTokens: suggestedBinding,
                        placement: placement
                    ) { token in
                        renderToken(token, node: activeNode, session: activeSession, namespace: activeNamespace)
                    }
                }
            } else {
                if let prompt {
                    content.searchable(
                        text: textBinding,
                        tokens: tokensBinding,
                        placement: placement,
                        prompt: prompt
                    ) { token in
                        renderToken(token, node: activeNode, session: activeSession, namespace: activeNamespace)
                    }
                } else {
                    content.searchable(
                        text: textBinding,
                        tokens: tokensBinding,
                        placement: placement
                    ) { token in
                        renderToken(token, node: activeNode, session: activeSession, namespace: activeNamespace)
                    }
                }
            }
            #else
            if let prompt {
                content.searchable(text: textBinding, placement: placement, prompt: prompt)
            } else {
                content.searchable(text: textBinding, placement: placement)
            }
            #endif
        } else {
            content
        }
    }
}

extension SearchFieldPlacement: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBase: "SearchFieldPlacement") {
            switch name {
            case "automatic":
                self = .automatic
            #if os(iOS) || os(macOS)
            case "toolbar":
                self = .toolbar
            case "sidebar":
                self = .sidebar
            #endif
            #if os(iOS)
            case "navigationBarDrawer":
                self = .navigationBarDrawer
            #endif
            default:
                return nil
            }
            return
        }

        #if os(iOS)
        if case .call(let functionCall) = syntax,
           functionCall.callee.memberName(allowingBase: "SearchFieldPlacement") == "navigationBarDrawer" {
            if let displayModeArg = functionCall.argument(named: "displayMode") {
                guard functionCall.arguments.count == 1,
                      let displayMode = SearchFieldPlacement.NavigationBarDrawerDisplayMode(syntax: displayModeArg.expression) else {
                    return nil
                }
                self = .navigationBarDrawer(displayMode: displayMode)
            } else if functionCall.arguments.isEmpty {
                self = .navigationBarDrawer(displayMode: .automatic)
            } else {
                return nil
            }
            return
        }
        #endif

        return nil
    }
}

#if os(iOS)
extension SearchFieldPlacement.NavigationBarDrawerDisplayMode: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBases: [
            "SearchFieldPlacement.NavigationBarDrawerDisplayMode",
            "NavigationBarDrawerDisplayMode"
        ]) else {
            return nil
        }

        switch name {
        case "always":
            self = .always
        case "automatic":
            self = .automatic
        default:
            return nil
        }
    }
}
#endif
