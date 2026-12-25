import SwiftUI
import FyreBridge

/// Says where the focus starts in a part of a page: `defaultFocus(attr(focus), "name")` starts at the element inside with
/// `focused(attr(focus), equals: "name")`.
enum DefaultFocusModifier: @unchecked Sendable {
    case defaultFocus(NodeAttributeReference<String?>, String, priority: DefaultFocusEvaluationPriority)
}

@available(iOS 17.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
extension DefaultFocusModifier: RuntimeViewModifier {
    static var baseName: String { "defaultFocus" }
    static var attributeReferences: [String] { ["0"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["priority"], maxUnlabeled: 2, modifier: "DefaultFocusModifier")

        guard let binding = syntax.unlabeledArgument(at: 0).flatMap({ NodeAttributeReference<String?>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DefaultFocusModifier", argument: "binding")
        }

        guard let valueArg = syntax.unlabeledArgument(at: 1),
              let value = valueArg.expression.memberName ?? String(syntax: valueArg.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DefaultFocusModifier", argument: "value")
        }

        let priority: DefaultFocusEvaluationPriority = try syntax.parseDefaultArgument(
            named: "priority",
            default: .automatic,
            modifier: "DefaultFocusModifier"
        )

        self = .defaultFocus(binding, value, priority: priority)
    }

    func body(content: Content) -> some View {
        switch self {
        case .defaultFocus(let reference, let value, let priority):
            DefaultFocusBody(reference: reference, value: value, priority: priority, content: content)
        }
    }
}

private struct DefaultFocusBody<Content: View>: View {
    let reference: NodeAttributeReference<String?>
    let value: String
    let priority: DefaultFocusEvaluationPriority
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @FocusState private var focus: String?

    var body: some View {
        if let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            let page = reference.focusBinding(node: node, session: session)
                .readOnly(isFrozenSnapshot || fyreContext.isFrozenSnapshot)
            content
                .transformEnvironment(\.fyreFocusAreas) { $0[reference.attributeName] = $focus }
                .defaultFocus($focus, value, priority: priority)
                .connect(
                    Binding(get: { focus }, set: { value in KeyboardFocus.moveToNewControl($focus, to: value, in: session) }),
                    with: page, nowhere: nil
                )
        } else {
            content
        }
    }
}

extension EnvironmentValues {
    /// The focus of each part of the page around an element that has `defaultFocus`, by the name of its attribute.
    @Entry var fyreFocusAreas: [String: FocusState<String?>.Binding] = [:]
}

// MARK: - DefaultFocusEvaluationPriority SyntaxConvertible

@available(iOS 17.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
extension DefaultFocusEvaluationPriority: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "DefaultFocusEvaluationPriority") else { return nil }
        switch name {
        case "automatic":
            self = .automatic
        case "userInitiated":
            self = .userInitiated
        default:
            return nil
        }
    }
}
