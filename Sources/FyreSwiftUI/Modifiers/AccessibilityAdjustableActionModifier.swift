import SwiftUI
import FyreBridge

/// Modifier for accessibility adjustable actions.
enum AccessibilityAdjustableActionModifier: @unchecked Sendable {
    case accessibilityAdjustableAction(String)
}

extension AccessibilityAdjustableActionModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityAdjustableAction" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AccessibilityAdjustableActionModifier")
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AccessibilityAdjustableActionModifier", argument: "handler")
        }
        let handler = try FyreEventName(argument, modifier: "AccessibilityAdjustableActionModifier")
        self = .accessibilityAdjustableAction(handler.rawValue)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .accessibilityAdjustableAction(let handler):
            AccessibilityAdjustableActionBody(content: _content, eventName: handler)
        }
    }
}

private struct AccessibilityAdjustableActionBody<Content: View>: View {
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    let content: Content
    let eventName: String

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.accessibilityAdjustableAction { direction in
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            let directionValue: String
            switch direction {
            case .increment:
                directionValue = "increment"
            case .decrement:
                directionValue = "decrement"
            @unknown default:
                directionValue = "unknown"
            }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detailJSON: "\"\(directionValue)\"",
                isFromUser: true
            )
        }
    }
}
