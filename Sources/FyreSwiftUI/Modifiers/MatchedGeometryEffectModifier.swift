import SwiftUI

/// Lets one element grow out of the place of another one. A script takes one of them away and adds the other one in the same animation.
///
/// ```vml
/// <NamespaceContext id="card">
///     <Image systemName="photo" style="matchedGeometryEffect(id: 'picture', in: card)" />
/// </NamespaceContext>
/// ```
///
/// Both have the same `id`, a text or a number, and `in` is the `id` of a `<NamespaceContext>` around them. `properties` is `.frame`, `.position` or
/// `.size`, and `anchor` the point at which they meet. With `isSource: false`, an element follows the other one. Exactly one of them leads.
enum MatchedGeometryEffectModifier: @unchecked Sendable {
    case matchedGeometryEffect(id: AnyHashable, in: String, properties: MatchedGeometryProperties, anchor: UnitPoint, isSource: Bool)
}

extension MatchedGeometryEffectModifier: RuntimeViewModifier {
    static var baseName: String { "matchedGeometryEffect" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["id", "in", "properties", "anchor", "isSource"],
            maxUnlabeled: 0,
            modifier: "MatchedGeometryEffectModifier"
        )
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedGeometryEffectModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., heroAnimation) or string literal (e.g., "heroAnimation")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MatchedGeometryEffectModifier", argument: "in")
        }

        let properties: MatchedGeometryProperties = try syntax.parseDefaultArgument(
            named: "properties",
            default: .frame,
            modifier: "MatchedGeometryEffectModifier"
        )
        let anchor: UnitPoint = try syntax.parseDefaultArgument(
            named: "anchor",
            default: .center,
            modifier: "MatchedGeometryEffectModifier"
        )
        let isSource: Bool = try syntax.parseDefaultArgument(
            named: "isSource",
            default: true,
            modifier: "MatchedGeometryEffectModifier"
        )
        self = .matchedGeometryEffect(id: id, in: namespaceId, properties: properties, anchor: anchor, isSource: isSource)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        MatchedGeometryEffectBody(modifier: self, content: _content)
    }
}

private struct MatchedGeometryEffectBody<Content: View>: View {
    let modifier: MatchedGeometryEffectModifier
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        switch modifier {
        case .matchedGeometryEffect(let id, let namespaceId, let properties, let anchor, let isSource):
            if let namespace = namespaces[namespaceId] {
                content.matchedGeometryEffect(id: id, in: namespace, properties: properties, anchor: anchor, isSource: isSource)
            } else {
                // Namespace not found - render content without the effect
                content
            }
        }
    }
}
