import SwiftUI
import FyreBridge

/// Modifier for handling delete command (macOS only).
#if os(macOS)
enum OnDeleteCommandModifier: @unchecked Sendable {
    case onDeleteCommand(perform: String)
}

extension OnDeleteCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onDeleteCommand" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnDeleteCommandModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnDeleteCommandModifier").rawValue
        } ?? "deleteCommand"
        self = .onDeleteCommand(perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onDeleteCommand(let perform):
            OnDeleteCommandModifierBody(eventName: perform, content: _content)
        }
    }
}

private struct OnDeleteCommandModifierBody<Content: View>: View {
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

        content.onDeleteCommand {
            guard let activeNode, let activeSession, activeSession.hearsKeys, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true, isPress: false)
        }
    }
}
#endif
