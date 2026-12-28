import SwiftUI
/// Shows the content of a template while people search.
///
/// ```vml
/// <NavigationStack>
///     <List query="" style="searchable(text: attr(query)).searchSuggestions(:suggestions)">
///         <Text>Earth</Text>
///         <Text template="suggestions" style="searchCompletion('Mars')">Mars</Text>
///         <Text template="suggestions" style="searchCompletion('Venus')">Venus</Text>
///     </List>
/// </NavigationStack>
/// ```
///
/// `searchSuggestions(.hidden, for: .content)` hides them in one place, `.menu` or `.content`.
enum SearchSuggestionsModifier: @unchecked Sendable {
    case searchSuggestions(suggestions: ViewReference)
    case visibility(Visibility, placements: SearchSuggestionsPlacement.Set)
}

extension SearchSuggestionsModifier: RuntimeViewModifier {
    static var baseName: String { "searchSuggestions" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["for"],
            maxUnlabeled: 1,
            modifier: "SearchSuggestionsModifier"
        )
        if let placementsArg = syntax.argument(named: "for") {
            guard let placements = SearchSuggestionsPlacement.Set(syntax: placementsArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "SearchSuggestionsModifier", argument: "for", reason: "expected menu, content or a list of them"
                )
            }
            guard let visibility = syntax.unlabeledArgument(at: 0).flatMap({ Visibility(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "SearchSuggestionsModifier", argument: "visibility")
            }
            self = .visibility(visibility, placements: placements)
            return
        }
        guard let suggestionsArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchSuggestionsModifier", argument: "suggestions")
        }
        guard let suggestions = ViewReference(syntax: suggestionsArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SearchSuggestionsModifier",
                argument: "suggestions",
                reason: "expected a template slot identifier"
            )
        }

        self = .searchSuggestions(suggestions: suggestions)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .searchSuggestions(let suggestions):
            SearchSuggestionsHost(suggestions: suggestions, content: _content)
        case .visibility(let visibility, let placements):
            _content.searchSuggestions(visibility, for: placements)
        }
    }
}

private struct SearchSuggestionsHost<Content: View>: View {
    let suggestions: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let boundContext = activeNode.map { fyreContext.withNode($0) } ?? fyreContext

        content.searchSuggestions {
            suggestions
                .environment(activeNode)
                .environment(\.fyreContext, boundContext)
        }
    }
}

extension SearchSuggestionsPlacement.Set: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var placements: SearchSuggestionsPlacement.Set = []
            for element in elements {
                guard let placement = SearchSuggestionsPlacement.Set(syntax: element) else { return nil }
                placements.formUnion(placement)
            }
            self = placements
            return
        }
        switch syntax.memberName(allowingBases: ["SearchSuggestionsPlacement.Set", "SearchSuggestionsPlacement"]) {
        case "menu": self = .menu
        case "content": self = .content
        default: return nil
        }
    }
}
