#if os(watchOS)
import SwiftUI
import FyreBridge

/// Modifier for tracking Digital Crown rotation on watchOS using unidirectional `attr(name)` reads
/// and upward `"change"` DOM events.
///
/// Usage:
/// ```html
/// <VStack crownValue="50" style="digitalCrownRotation(attr(crownValue))">
///     <Text>Crown: 50</Text>
/// </VStack>
/// ```
@MainActor
public enum DigitalCrownRotationModifier: @unchecked Sendable {
    /// digitalCrownRotation(attr(crownValue))
    case attributeReference(NodeAttributeReference<Double>)
}

extension DigitalCrownRotationModifier: RuntimeViewModifier {
    public static var baseName: String { "digitalCrownRotation" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "DigitalCrownRotationModifier")
        guard let firstArg = syntax.unlabeledArgument(at: 0),
              let attrRef = NodeAttributeReference<Double>(syntax: firstArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DigitalCrownRotationModifier", argument: "detent")
        }
        self = .attributeReference(attrRef)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        DigitalCrownRotationModifierBody(modifier: self, content: _content)
    }
}

/// Internal view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct DigitalCrownRotationModifierBody: View {
    let modifier: DigitalCrownRotationModifier
    let content: DigitalCrownRotationModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if let activeNode, let activeSession {
            switch modifier {
            case .attributeReference(let attrRef):
                content.digitalCrownRotation(attrRef.changeBinding(node: activeNode, session: activeSession).readOnly(effectiveFrozen))
            }
        } else {
            content
        }
    }
}
#endif
