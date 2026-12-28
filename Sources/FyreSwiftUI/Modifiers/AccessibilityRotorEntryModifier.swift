import SwiftUI

/// Marks the element to which an entry of an `accessibilityRotor` leads.
///
/// ```vml
/// <NamespaceContext id="story">
///     <VStack style="accessibilityRotor('Chapters', entries: 'chapters')">
///         <Text style="accessibilityRotorEntry(id: 'one', in: story)">The harbor</Text>
///         <Text>It was still dark when the first boat came in.</Text>
///         <AccessibilityRotorEntry template="chapters" label="The harbor" id="one" namespace="story" />
///     </VStack>
/// </NamespaceContext>
/// ```
///
/// The entry has the same `id`, and `in` is the `id` of a `<NamespaceContext>` around both.
enum AccessibilityRotorEntryModifier: @unchecked Sendable {
    case accessibilityRotorEntry(id: AnyHashable, in: String)
}

extension AccessibilityRotorEntryModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityRotorEntry" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["id", "in"], maxUnlabeled: 0, modifier: "AccessibilityRotorEntryModifier")
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityRotorEntryModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., headings) or string literal (e.g., "headings")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityRotorEntryModifier", argument: "in")
        }

        self = .accessibilityRotorEntry(id: id, in: namespaceId)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        AccessibilityRotorEntryBody(modifier: self, content: _content)
    }
}

private struct AccessibilityRotorEntryBody<Content: View>: View {
    let modifier: AccessibilityRotorEntryModifier
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        switch modifier {
        case .accessibilityRotorEntry(let id, let namespaceId):
            if let namespace = namespaces[namespaceId] {
                content.accessibilityRotorEntry(id: id, in: namespace)
            } else {
                // Namespace not found - render content without the effect
                content
            }
        }
    }
}
