import Foundation
import SwiftUI
import FyreBridge

/// Modifier for adding search functionality to views using unidirectional `attr(name)` reads
/// and upward `"input"` / `"change"` DOM events.
/// Supports:
/// - `.searchable(text: attr(searchText))`
/// - `.searchable(text: attr(searchText), prompt: "Search...")`
/// - `.searchable(text: attr(searchText), placement: .sidebar)`
/// - `.searchable(text: attr(searchText), isPresented: attr(isSearching))`
/// - `.searchable(text: attr(searchText), tokens: attr(searchTokens), token: :tokenTemplate)`
/// - `.searchable(text: attr(searchText), tokens: attr(searchTokens), suggestedTokens: attr(suggestions), token: :tokenTemplate)`
///
/// `token` names one element for each token, and its `tag` says for which one, as with the choices of a `<Picker>`. A token
/// without such an element shows its `label`.
enum SearchableModifier: @unchecked Sendable {
    case searchable(text: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?, isPresented: NodeAttributeReference<Bool>?)
    case searchableWithTokens(text: NodeAttributeReference<String>, tokens: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?, token: ViewReference, isPresented: NodeAttributeReference<Bool>?)
    case searchableWithSuggestedTokens(text: NodeAttributeReference<String>, tokens: NodeAttributeReference<String>, suggestedTokens: NodeAttributeReference<String>, placement: SearchFieldPlacement, prompt: String?, token: ViewReference, isPresented: NodeAttributeReference<Bool>?)
}

extension SearchableModifier: RuntimeViewModifier {
    static var baseName: String { "searchable" }
    static var attributeReferences: [String] { ["text", "tokens", "suggestedTokens", "isPresented"] }

    init(syntax: ModifierCall) throws {
        var labels: Set<String> = ["text", "placement", "prompt", "tokens", "suggestedTokens", "token"]
        #if os(iOS) || os(macOS) || os(visionOS)
        labels.insert("isPresented")
        #endif
        try syntax.validateArguments(allowedLabels: labels, maxUnlabeled: 0, modifier: "SearchableModifier")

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
        var isPresented: NodeAttributeReference<Bool>?
        if let argument = syntax.argument(named: "isPresented") {
            guard let reference = NodeAttributeReference<Bool>(syntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(modifier: "SearchableModifier", argument: "isPresented", reason: "expected attr(name)")
            }
            isPresented = reference
        }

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
                self = .searchableWithSuggestedTokens(text: text, tokens: tokens, suggestedTokens: suggestedTokens, placement: placement, prompt: prompt, token: token, isPresented: isPresented)
                return
            }
            self = .searchableWithTokens(text: text, tokens: tokens, placement: placement, prompt: prompt, token: token, isPresented: isPresented)
            return
        }

        if syntax.argument(named: "token") != nil || syntax.argument(named: "suggestedTokens") != nil {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchableModifier", argument: "tokens")
        }

        self = .searchable(text: text, placement: placement, prompt: prompt, isPresented: isPresented)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .searchable(let text, let placement, let prompt, let isPresented):
            SearchableModifierBody(text: text, placement: placement, prompt: prompt, isPresented: isPresented, content: _content)
        case .searchableWithTokens(let text, let tokens, let placement, let prompt, let token, let isPresented):
            SearchableWithTokensModifierBody(text: text, tokens: tokens, suggestedTokens: nil, placement: placement, prompt: prompt, tokenTemplate: token, isPresented: isPresented, content: _content)
        case .searchableWithSuggestedTokens(let text, let tokens, let suggestedTokens, let placement, let prompt, let token, let isPresented):
            SearchableWithTokensModifierBody(text: text, tokens: tokens, suggestedTokens: suggestedTokens, placement: placement, prompt: prompt, tokenTemplate: token, isPresented: isPresented, content: _content)
        }
    }
}

@MainActor
private enum SearchableBindingSupport {
    static let jsonEncoder = JSONEncoder()
    static let jsonDecoder = JSONDecoder()
}

/// Helper view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct SearchableModifierBody<Content: View>: View {
    let text: NodeAttributeReference<String>
    let placement: SearchFieldPlacement
    let prompt: String?
    let isPresented: NodeAttributeReference<Bool>?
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
            let searched = content.reportingSearchEnd(to: activeSession, of: activeNode, isFrozen: frozen, sendsDismiss: isPresented == nil)
            let promptText = prompt.map { SwiftUI.Text($0) }
            SearchText(
                attribute: text,
                node: activeNode,
                session: activeSession,
                isFrozen: frozen
            ) { textBinding in
                #if os(iOS) || os(macOS) || os(visionOS)
                if let isPresented {
                    SearchPresentation(attribute: isPresented, node: activeNode, session: activeSession, isFrozen: frozen) { presented in
                        searched.searchable(text: textBinding, isPresented: presented, placement: placement, prompt: promptText)
                    }
                } else {
                    searched.searchable(text: textBinding, placement: placement, prompt: promptText)
                }
                #else
                searched.searchable(text: textBinding, placement: placement, prompt: promptText)
                #endif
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

/// Helper view for `searchable` with tokens.
private struct SearchableWithTokensModifierBody<Content: View>: View {
    let text: NodeAttributeReference<String>
    let tokens: NodeAttributeReference<String>
    let suggestedTokens: NodeAttributeReference<String>?
    let placement: SearchFieldPlacement
    let prompt: String?
    let tokenTemplate: ViewReference
    let isPresented: NodeAttributeReference<Bool>?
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
        return Binding(
            get: {
                guard let jsonString = reference.text(on: node),
                      let data = jsonString.data(using: .utf8),
                      let decoded = try? SearchableBindingSupport.jsonDecoder.decode([SearchToken].self, from: data) else {
                    return []
                }
                return decoded
            },
            set: { newValue in
                guard !session.drops("change", of: node, if: frozen) else { return }
                guard let data = try? SearchableBindingSupport.jsonEncoder.encode(newValue),
                      let jsonString = String(data: data, encoding: .utf8) else {
                    return
                }
                reference.report(
                    json: jsonString, isInAttribute: reference.text(on: node) == jsonString, to: node, in: session,
                    isFromUser: true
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
        #if os(macOS)
        // A Mac shows nothing for the element with the tag of its token (#338). So each token has the whole template here.
        if let templateName = tokenTemplate.reference, node.hasTemplate(templateName) {
            tokenTemplate
                .environment(\.fyreContext, boundContext)
                .environment(node)
                .fyreSessionEnvironment(session, namespace: namespace)
        } else {
            SwiftUI.Text(token.label)
        }
        #else
        let element = tokenTemplate.reference.flatMap { name in
            node.childNodes(in: name).first { $0.attributeValue(for: "tag") == token.id }
        }
        if let element {
            NodeView(node: element)
                .environment(\.fyreContext, boundContext)
                .environment(node)
                .fyreSessionEnvironment(session, namespace: namespace)
        } else {
            SwiftUI.Text(token.label)
        }
        #endif
    }

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let activeNamespace = fyreNamespace ?? fyreContext.namespace
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            let searched = content.reportingSearchEnd(to: activeSession, of: activeNode, isFrozen: frozen, sendsDismiss: isPresented == nil)
            let promptText = prompt.map { SwiftUI.Text($0) }
            SearchText(
                attribute: text,
                node: activeNode,
                session: activeSession,
                isFrozen: frozen
            ) { textBinding in
                #if os(iOS) || os(macOS) || os(visionOS)
                let tokensBinding = parseTokensBinding(tokens, node: activeNode, session: activeSession, frozen: frozen)
                let suggestedBinding = suggestedTokens.map { parseTokensBinding($0, node: activeNode, session: activeSession, frozen: frozen) }
                let token = { (token: SearchToken) in
                    renderToken(token, node: activeNode, session: activeSession, namespace: activeNamespace)
                }
                if let isPresented {
                    SearchPresentation(attribute: isPresented, node: activeNode, session: activeSession, isFrozen: frozen) { presented in
                        if let suggestedBinding {
                            searched.searchable(
                                text: textBinding, tokens: tokensBinding, suggestedTokens: suggestedBinding,
                                isPresented: presented, placement: placement, prompt: promptText, token: token
                            )
                        } else {
                            searched.searchable(
                                text: textBinding, tokens: tokensBinding, isPresented: presented, placement: placement,
                                prompt: promptText, token: token
                            )
                        }
                    }
                } else if let suggestedBinding {
                    searched.searchable(
                        text: textBinding, tokens: tokensBinding, suggestedTokens: suggestedBinding, placement: placement,
                        prompt: promptText, token: token
                    )
                } else {
                    searched.searchable(
                        text: textBinding, tokens: tokensBinding, placement: placement, prompt: promptText, token: token
                    )
                }
                #else
                searched.searchable(text: textBinding, placement: placement, prompt: promptText)
                #endif
            }
        } else {
            content
        }
    }
}

extension SearchFieldPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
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
    init?(syntax: ModifierExpr) {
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
