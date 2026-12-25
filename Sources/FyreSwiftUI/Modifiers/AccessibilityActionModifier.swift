import SwiftUI
import FyreBridge

/// Modifier for adding accessibility actions to views.
enum AccessibilityActionModifier: @unchecked Sendable {
    case accessibilityActionKind(SwiftUI.AccessibilityActionKind, String)
    case accessibilityActionNamed(String, String)
    /// `accessibilityAction(action: marked, label: name)`, whose name is the view in the template `name`.
    case accessibilityActionLabelled(ViewReference, String)
}

extension AccessibilityActionModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityAction" }

    init(syntax: ModifierCall) throws {
        if let labelArg = syntax.argument(named: "label") {
            let modifier = "AccessibilityActionModifier"
            try syntax.validateArguments(allowedLabels: ["action", "label"], modifier: modifier)
            guard let label = ViewReference(syntax: labelArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "label", reason: "expected a template slot identifier"
                )
            }
            let action = try syntax.argument(named: "action").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "accessibilityAction"
            self = .accessibilityActionLabelled(label, action)
            return
        }

        var errors: [Error] = []

        do {
            try syntax.validateArguments(allowedLabels: ["named", "perform"], maxUnlabeled: 0, modifier: "AccessibilityActionModifier")
            guard let named = syntax.argument(named: "named").flatMap({ String(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityActionModifier", argument: "named")
            }
            let perform = try syntax.argument(named: "perform").map {
                try FyreEventName($0, modifier: "AccessibilityActionModifier").rawValue
            } ?? "accessibilityAction"
            self = .accessibilityActionNamed(named, perform)
            return
        } catch {
            errors.append(error)
        }

        do {
            try syntax.validateArguments(allowedLabels: ["perform"], maxUnlabeled: 1, modifier: "AccessibilityActionModifier")
            let kind: SwiftUI.AccessibilityActionKind = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "actionKind", default: .default, modifier: "AccessibilityActionModifier")
            let perform = try syntax.argument(named: "perform").map {
                try FyreEventName($0, modifier: "AccessibilityActionModifier").rawValue
            } ?? "accessibilityAction"
            self = .accessibilityActionKind(kind, perform)
            return
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "AccessibilityActionModifier", errors: errors)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .accessibilityActionKind(let kind, let eventName):
            AccessibilityActionKindBody(kind: kind, eventName: eventName, content: _content)
        case .accessibilityActionNamed(let name, let eventName):
            AccessibilityActionNamedBody(name: name, eventName: eventName, content: _content)
        case .accessibilityActionLabelled(let label, let eventName):
            AccessibilityActionLabelledBody(label: label, eventName: eventName, content: _content)
        }
    }
}

private struct AccessibilityActionKindBody<Content: View>: View {
    let kind: SwiftUI.AccessibilityActionKind
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.accessibilityAction(kind) {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true)
        }
    }
}

private struct AccessibilityActionNamedBody<Content: View>: View {
    let name: String
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.accessibilityAction(named: name) {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detail: ["name": name], isFromUser: true)
        }
    }
}

private struct AccessibilityActionLabelledBody<Content: View>: View {
    let label: ViewReference
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.accessibilityAction {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true)
        } label: {
            label
        }
    }
}
