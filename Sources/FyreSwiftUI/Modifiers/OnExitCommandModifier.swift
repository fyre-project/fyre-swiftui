import SwiftUI
import FyreBridge

/// Modifier for handling the exit command (Menu button on tvOS, Escape key on macOS).
#if os(macOS) || os(tvOS)
enum OnExitCommandModifier: @unchecked Sendable {
    case onExitCommand(perform: String)
}

extension OnExitCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onExitCommand" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnExitCommandModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnExitCommandModifier").rawValue
        } ?? "exitCommand"
        self = .onExitCommand(perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onExitCommand(let perform):
            OnExitCommandModifierBody(eventName: perform, content: _content)
        }
    }
}

private struct OnExitCommandModifierBody<Content: View>: View {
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

        content.onExitCommand {
            guard let activeNode, let activeSession, activeSession.hearsKeys, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true, isPress: false)
        }
    }
}
#endif
