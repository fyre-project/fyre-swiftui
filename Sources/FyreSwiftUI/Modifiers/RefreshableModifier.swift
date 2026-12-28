import SwiftUI
import FyreBridge

/// Lets the user pull a view down for new data. ``FyreRefreshes`` says how long the spinner stays.
enum RefreshableModifier: @unchecked Sendable {
    case refreshable(action: String)
}

extension RefreshableModifier: RuntimeViewModifier {
    static var baseName: String { "refreshable" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["action"],
            maxUnlabeled: 0,
            modifier: "RefreshableModifier"
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "RefreshableModifier").rawValue
        } ?? "refresh"
        self = .refreshable(action: action)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .refreshable(let action):
            RefreshableModifierBody(eventName: action, content: _content)
        }
    }
}

private struct RefreshableModifierBody<Content: View>: View {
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

        // The page can take as long as it wants, and a tab whose app lets go of it has to close. So this must not hold the whole view.
        content.refreshable { [weak activeNode, weak activeSession, eventName] in
            guard let spinner = activeSession?.refresh(activeNode, event: eventName, isFrozen: frozen) else { return }
            // SwiftUI cancels this when the content of a `ScrollView` changes, but the script goes on loading. A task of its own does not hear
            // of that.
            await Task { for await _ in spinner {} }.value
        }
    }
}
