import SwiftUI
import FyreBridge

/// Modifier for adding rename action functionality.
@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
enum RenameActionModifier: @unchecked Sendable {
    case renameAction(action: String)
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
extension RenameActionModifier: RuntimeViewModifier {
    static var baseName: String { "renameAction" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["action"],
            maxUnlabeled: 0,
            modifier: "RenameActionModifier"
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "RenameActionModifier").rawValue
        } ?? "rename"
        self = .renameAction(action: action)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .renameAction(let action):
            RenameActionModifierBody(eventName: action, content: _content)
        }
    }
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
private struct RenameActionModifierBody<Content: View>: View {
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

        content.renameAction {
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: frozen) else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}", isFromUser: true)
        }
    }
}
