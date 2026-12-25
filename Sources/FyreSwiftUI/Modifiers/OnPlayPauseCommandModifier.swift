import SwiftUI
import FyreBridge

/// Modifier for handling play/pause commands on tvOS.
#if os(tvOS)
enum OnPlayPauseCommandModifier: @unchecked Sendable {
    case onPlayPauseCommand(perform: String)
}

extension OnPlayPauseCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onPlayPauseCommand" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnPlayPauseCommandModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnPlayPauseCommandModifier").rawValue
        } ?? "playPause"
        self = .onPlayPauseCommand(perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onPlayPauseCommand(let perform):
            OnPlayPauseCommandModifierBody(eventName: perform, content: _content)
        }
    }
}

private struct OnPlayPauseCommandModifierBody<Content: View>: View {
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

        content.onPlayPauseCommand {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true, isPress: false)
        }
    }
}
#endif
