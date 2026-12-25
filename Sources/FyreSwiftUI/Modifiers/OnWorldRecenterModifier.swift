import SwiftUI
import FyreBridge

/// Modifier for responding to world recentering events in visionOS.
#if os(visionOS)
@available(visionOS 26.0, *)
enum OnWorldRecenterModifier: @unchecked Sendable {
    case onWorldRecenter(action: String)
}

@available(visionOS 26.0, *)
extension OnWorldRecenterModifier: RuntimeViewModifier {
    static var baseName: String { "onWorldRecenter" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["action"],
            maxUnlabeled: 0,
            modifier: "OnWorldRecenterModifier"
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "OnWorldRecenterModifier").rawValue
        } ?? "worldRecenter"
        self = .onWorldRecenter(action: action)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onWorldRecenter(let action):
            OnWorldRecenterModifierBody(eventName: action, content: _content)
        }
    }
}

@available(visionOS 26.0, *)
private struct OnWorldRecenterModifierBody<Content: View>: View {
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

        content.onWorldRecenter { phase in
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detail: ["phase": String(describing: phase)]
            )
        }
    }
}
#endif
