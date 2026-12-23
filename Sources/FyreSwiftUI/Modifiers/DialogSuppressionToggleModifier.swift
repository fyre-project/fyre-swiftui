import SwiftUI
import FyreBridge

/// Modifier for dialog suppression toggle (macOS 14+), using unidirectional `attr(name)` reads
/// and standard upward `"change"` DOM events.
@MainActor
public enum DialogSuppressionToggleModifier: @unchecked Sendable {
    case titleIsSuppressed(title: String, isSuppressed: NodeAttributeReference<Bool>)
    case isSuppressed(isSuppressed: NodeAttributeReference<Bool>)
}

extension DialogSuppressionToggleModifier: RuntimeViewModifier {
    public static var baseName: String { "dialogSuppressionToggle" }
    public static var attributeReferences: [String] { ["isSuppressed"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["isSuppressed"], maxUnlabeled: 1, modifier: "DialogSuppressionToggleModifier")
        guard let isSuppressed = syntax.argument(named: "isSuppressed").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DialogSuppressionToggleModifier", argument: "isSuppressed")
        }

        if let titleArg = syntax.unlabeledArgument(at: 0) {
            guard let title = String(syntax: titleArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "DialogSuppressionToggleModifier",
                    argument: "title",
                    reason: "expected String literal"
                )
            }
            self = .titleIsSuppressed(title: title, isSuppressed: isSuppressed)
            return
        }

        self = .isSuppressed(isSuppressed: isSuppressed)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        DialogSuppressionToggleModifierBody(modifier: self, content: _content)
    }
}

/// Internal view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct DialogSuppressionToggleModifierBody: View {
    let modifier: DialogSuppressionToggleModifier
    let content: DialogSuppressionToggleModifier.Content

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
            case .titleIsSuppressed(let title, let isSuppressed):
                content.dialogSuppressionToggle(title, isSuppressed: isSuppressed.changeBinding(node: activeNode, session: activeSession).readOnly(effectiveFrozen))
            case .isSuppressed(let isSuppressed):
                content.dialogSuppressionToggle(isSuppressed: isSuppressed.changeBinding(node: activeNode, session: activeSession).readOnly(effectiveFrozen))
            }
        } else {
            content
        }
    }
}
