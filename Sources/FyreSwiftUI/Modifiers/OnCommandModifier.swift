#if os(macOS)
import SwiftUI
import FyreBridge

/// Modifier for handling Objective-C selector commands (macOS only).
enum OnCommandModifier: @unchecked Sendable {
    case onCommand(selector: ObjectiveC.Selector, perform: String)
}

extension OnCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onCommand" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 1,
            modifier: "OnCommandModifier"
        )
        guard let selectorArg = syntax.unlabeledArgument(at: 0),
              let selectorName = String(syntax: selectorArg.expression),
              !selectorName.isEmpty else {
            throw ModifierParseError.missingRequiredArgument(modifier: "OnCommandModifier", argument: "selector")
        }
        let selector = ObjectiveC.Selector(selectorName)
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnCommandModifier").rawValue
        } ?? "command"
        self = .onCommand(selector: selector, perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onCommand(let selector, let perform):
            OnCommandModifierBody(selector: selector, eventName: perform, content: _content)
        }
    }
}

private struct OnCommandModifierBody<Content: View>: View {
    let selector: ObjectiveC.Selector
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

        content.onCommand(selector) {
            guard let activeNode, let activeSession, activeSession.hearsKeys, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detail: ["selector": String(describing: selector)],
                isFromUser: true,
                isPress: false
            )
        }
    }
}
#endif
