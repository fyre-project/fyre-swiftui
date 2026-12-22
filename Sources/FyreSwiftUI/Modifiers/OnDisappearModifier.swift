import SwiftUI
import FyreBridge

/// Modifier for handling view disappearance.
public enum OnDisappearModifier: @unchecked Sendable {
    case onDisappear(perform: String)
}

extension OnDisappearModifier: RuntimeViewModifier {
    public static var baseName: String { "onDisappear" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnDisappearModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnDisappearModifier").rawValue
        } ?? "disappear"
        self = .onDisappear(perform: perform)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onDisappear(let perform):
            OnDisappearModifierBody(eventName: perform, content: _content)
        }
    }
}

private struct OnDisappearModifierBody<Content: View>: View {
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

        content.onDisappear {
            guard !frozen, let activeNode, let activeSession else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}")
        }
    }
}
