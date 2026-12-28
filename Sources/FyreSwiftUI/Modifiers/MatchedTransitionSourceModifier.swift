import SwiftUI

/// Names the element out of which the next page grows, with `navigationTransition(.zoom(sourceID: 'p1', in: photos))` on that page.
///
/// ```vml
/// <NamespaceContext id="photos">
///     <Image systemName="photo" style="matchedTransitionSource(id: 'p1', in: photos)" />
/// </NamespaceContext>
/// ```
///
/// `id` is a text or a number, and `in` the `id` of a `<NamespaceContext>`. All pages of a tab share the names, so the other element can be on the
/// next page.
enum MatchedTransitionSourceModifier: @unchecked Sendable {
    case matchedTransitionSource(id: AnyHashable, in: String)
}

extension MatchedTransitionSourceModifier: RuntimeViewModifier {
    static var baseName: String { "matchedTransitionSource" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["id", "in"], maxUnlabeled: 0, modifier: "MatchedTransitionSourceModifier")
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedTransitionSourceModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., zoomTransition) or string literal (e.g., "zoomTransition")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedTransitionSourceModifier", argument: "in")
        }

        self = .matchedTransitionSource(id: id, in: namespaceId)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        MatchedTransitionSourceBody(modifier: self, content: _content)
    }
}

private struct MatchedTransitionSourceBody<Content: View>: View {
    let modifier: MatchedTransitionSourceModifier
    let content: Content

    @Environment(\.navigationTransitionNamespace) private var tabNamespace

    var body: some View {
        switch modifier {
        case .matchedTransitionSource(let id, let namespace):
            if let tabNamespace {
                content.matchedTransitionSource(
                    id: NavigationTransitionID(namespace: namespace, id: id),
                    in: tabNamespace
                )
            } else {
                content
            }
        }
    }
}

#if os(iOS)
/// A toolbar item with its glass background is the source, not only what it shows.
extension MatchedTransitionSourceModifier: FyreElementModifier {
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }
}
#endif
