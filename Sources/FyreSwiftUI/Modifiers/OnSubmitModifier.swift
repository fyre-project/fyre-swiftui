import SwiftUI
import FyreBridge

/// Modifier for handling submit actions on text fields and other inputs.
enum OnSubmitModifier: @unchecked Sendable {
    case onSubmit(of: SubmitTriggers, action: String)
}

extension OnSubmitModifier: RuntimeViewModifier {
    static var baseName: String { "onSubmit" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["of", "action"],
            maxUnlabeled: 0,
            modifier: "OnSubmitModifier"
        )
        let of: SubmitTriggers = try syntax.parseDefaultArgument(
            named: "of",
            default: .text,
            modifier: "OnSubmitModifier"
        )
        guard let action = syntax.argument(named: "action") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "OnSubmitModifier", argument: "action")
        }
        self = .onSubmit(of: of, action: try FyreEventName(action, modifier: "OnSubmitModifier").rawValue)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onSubmit(let of, let action):
            OnSubmitModifierBody(triggers: of, eventName: action, content: _content)
        }
    }
}

private struct OnSubmitModifierBody<Content: View>: View {
    let triggers: SubmitTriggers
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content.onSubmit(of: triggers) {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.submit(activeNode.id, name: eventName)
        }
    }
}

extension SubmitTriggers: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var combined: SubmitTriggers = []
            for element in elements {
                if case .array = element { return nil }
                guard let single = Self.parseSingle(element) else { return nil }
                combined.formUnion(single)
            }
            self = combined
            return
        }

        guard let single = Self.parseSingle(syntax) else { return nil }
        self = single
    }

    private static func parseSingle(_ syntax: ModifierExpr) -> SubmitTriggers? {
        guard let name = syntax.memberName(allowingBase: "SubmitTriggers") else {
            return nil
        }

        switch name {
        case "text":
            return .text
        case "search":
            return .search
        default:
            return nil
        }
    }
}
