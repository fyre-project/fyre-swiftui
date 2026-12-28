import SwiftUI

/// Tells VoiceOver which text is the label of which control, although the two stand apart.
///
/// ```vml
/// <NamespaceContext id="form">
///     <Text style="accessibilityLabeledPair(role: .label, id: 'city', in: form)">City</Text>
///     <TextField name="city" style="accessibilityLabeledPair(role: .content, id: 'city', in: form)" />
/// </NamespaceContext>
/// ```
///
/// Both have the same `id`, a text or a number, and `in` is the `id` of a `<NamespaceContext>` around them.
enum AccessibilityLabeledPairModifier: @unchecked Sendable {
    case accessibilityLabeledPair(role: SwiftUI.AccessibilityLabeledPairRole, id: AnyHashable, in: String)
}

extension AccessibilityLabeledPairModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityLabeledPair" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["role", "id", "in"], maxUnlabeled: 0, modifier: "AccessibilityLabeledPairModifier")
        guard let role = syntax.argument(named: "role").flatMap({ SwiftUI.AccessibilityLabeledPairRole(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityLabeledPairModifier", argument: "role")
        }
        guard let id = syntax.argument(named: "id").flatMap({ AnyHashable(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityLabeledPairModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., myAccessibility) or string literal (e.g., "myAccessibility")
        let namespaceId: String
        if let identifierName = syntax.argument(named: "in")?.expression.identifierName {
            namespaceId = identifierName
        } else if let stringLiteral = syntax.argument(named: "in").flatMap({ String(syntax: $0.expression) }) {
            namespaceId = stringLiteral
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityLabeledPairModifier", argument: "in")
        }

        self = .accessibilityLabeledPair(role: role, id: id, in: namespaceId)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        AccessibilityLabeledPairBody(modifier: self, content: _content)
    }
}

private struct AccessibilityLabeledPairBody<Content: View>: View {
    let modifier: AccessibilityLabeledPairModifier
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        switch modifier {
        case .accessibilityLabeledPair(let role, let id, let namespaceId):
            if let namespace = namespaces[namespaceId] {
                content.accessibilityLabeledPair(role: role, id: id, in: namespace)
            } else {
                // Namespace not found - render content without the effect
                content
            }
        }
    }
}
