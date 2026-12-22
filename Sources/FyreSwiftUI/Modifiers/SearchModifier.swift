import SwiftUI
import FyreBridge

/// Modifier for adding basic search functionality to views using unidirectional `attr(name)` reads
/// and upward `"input"` DOM events.
public enum SearchModifier: @unchecked Sendable {
    case search(text: NodeAttributeReference<String>)
}

extension SearchModifier: RuntimeViewModifier {
    public static var baseName: String { "search" }
    public static var attributeReferences: [String] { ["text"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["text"],
            maxUnlabeled: 0,
            modifier: "SearchModifier"
        )
        // Parse text binding (required)
        guard let textArg = syntax.argument(named: "text") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchModifier", argument: "text")
        }
        guard let text = NodeAttributeReference<String>(syntax: textArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SearchModifier",
                argument: "text",
                reason: "expected an attr(name) reference"
            )
        }

        self = .search(text: text)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .search(let text):
            SearchModifierBody(text: text, content: _content)
        }
    }
}

/// Helper view that resolves `NodeAttributeReference` to a unidirectional SwiftUI `Binding`.
private struct SearchModifierBody<Content: View>: View {
    let text: NodeAttributeReference<String>
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session

        if let activeNode, let activeSession {
            let searched = content.reportingSearchEnd(to: activeSession, of: activeNode, isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot)
            SearchText(
                attribute: text,
                node: activeNode,
                session: activeSession,
                isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
            ) { text in
                searched.searchable(text: text)
            }
        } else {
            content
        }
    }
}
