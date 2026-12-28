import SwiftUI

/// Links elements that stand far from each other, so that people with VoiceOver can go straight from one to the next.
///
/// ```vml
/// <NamespaceContext id="recipe">
///     <Text style="accessibilityLinkedGroup(id: 'flour', in: recipe)">500 g of flour</Text>
///     <Text style="accessibilityLinkedGroup(id: 'flour', in: recipe)">Sift the flour into a bowl</Text>
/// </NamespaceContext>
/// ```
///
/// All elements with the same `id`, a text or a number, belong together. `in` is the `id` of a `<NamespaceContext>` around them.
enum AccessibilityLinkedGroupModifier: @unchecked Sendable {
    case accessibilityLinkedGroup(id: AnyHashable, in: String)
}

extension AccessibilityLinkedGroupModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityLinkedGroup" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["id", "in"], maxUnlabeled: 0, modifier: "AccessibilityLinkedGroupModifier")
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityLinkedGroupModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., linkedGroup) or string literal (e.g., "linkedGroup")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityLinkedGroupModifier", argument: "in")
        }

        self = .accessibilityLinkedGroup(id: id, in: namespaceId)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        AccessibilityLinkedGroupBody(modifier: self, content: _content)
    }
}

private struct AccessibilityLinkedGroupBody<Content: View>: View {
    let modifier: AccessibilityLinkedGroupModifier
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        switch modifier {
        case .accessibilityLinkedGroup(let id, let namespaceId):
            if let namespace = namespaces[namespaceId] {
                content.accessibilityLinkedGroup(id: id, in: namespace)
            } else {
                // Namespace not found - render content without the effect
                content
            }
        }
    }
}
