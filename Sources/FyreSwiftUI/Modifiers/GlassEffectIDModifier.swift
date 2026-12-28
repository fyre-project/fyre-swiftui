import SwiftUI

/// Names a glass effect, so that one flows into another one when they come and go. visionOS has none.
///
/// ```vml
/// <NamespaceContext id="player">
///     <GlassEffectContainer>
///         <Button style="glassEffect().glassEffectID('play', in: player)">Play</Button>
///     </GlassEffectContainer>
/// </NamespaceContext>
/// ```
///
/// The name is a text, a number or `nil`, and `in` is the `id` of a `<NamespaceContext>` around the elements.
enum GlassEffectIDModifier: @unchecked Sendable {
    case glassEffectID(id: AnyHashableSendable?, in: String)
}

extension GlassEffectIDModifier: RuntimeViewModifier {
    static var baseName: String { "glassEffectID" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["in"], maxUnlabeled: 1, modifier: "GlassEffectIDModifier")

        // Parse id - can be nil, string, int, double, bool, or identifier.
        let id: AnyHashableSendable?
        if let firstArg = syntax.unlabeledArgument(at: 0) {
            if firstArg.expression.isNil {
                id = nil
            } else if let parsedId = AnyHashableSendable(syntax: firstArg.expression) {
                id = parsedId
            } else if let identifierName = firstArg.expression.identifierName {
                id = AnyHashableSendable(identifierName)
            } else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassEffectIDModifier",
                    argument: "id",
                    reason: "expected string, number, identifier, or nil"
                )
            }
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "GlassEffectIDModifier", argument: "id")
        }

        // Parse namespace as identifier (e.g., heroAnimation) or string literal (e.g., "heroAnimation").
        let namespaceId: String
        if let inArg = syntax.argument(named: "in") {
            if let identifierName = inArg.expression.identifierName {
                namespaceId = identifierName
            } else if let stringLiteral = String(syntax: inArg.expression) {
                namespaceId = stringLiteral
            } else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "GlassEffectIDModifier",
                    argument: "in",
                    reason: "expected namespace identifier or string literal"
                )
            }
        } else {
            throw ModifierParseError.missingRequiredArgument(modifier: "GlassEffectIDModifier", argument: "in")
        }

        self = .glassEffectID(id: id, in: namespaceId)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if !os(visionOS)
        switch self {
        case .glassEffectID(let id, let namespaceId):
            GlassEffectIDBody(id: id, namespaceId: namespaceId, content: _content)
        }
        #else
        _content
        #endif
    }
}

#if !os(visionOS)
private struct GlassEffectIDBody<Content: View>: View {
    let id: AnyHashableSendable?
    let namespaceId: String
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        if let namespace = namespaces[namespaceId] {
            content.glassEffectID(id, in: namespace)
        } else {
            // Namespace not found - render content without the effect.
            content
        }
    }
}
#endif

struct AnyHashableSendable: Hashable, @unchecked Sendable, SyntaxConvertible {
    let value: AnyHashable

    init?(syntax: ModifierExpr) {
        guard let value = AnyHashable(syntax: syntax)
        else { return nil }
        self.value = value
    }

    init(_ value: some Hashable & Sendable) {
        self.value = AnyHashable(value)
    }
}
