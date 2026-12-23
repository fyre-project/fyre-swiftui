import SwiftUI
import FyreBridge

/// Modifier for handling view appearance.
public enum OnAppearModifier: @unchecked Sendable {
    case onAppear(perform: String)
}

extension OnAppearModifier: RuntimeViewModifier {
    public static var baseName: String { "onAppear" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnAppearModifier"
        )
        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnAppearModifier").rawValue
        } ?? "appear"
        self = .onAppear(perform: perform)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onAppear(let perform):
            OnAppearModifierBody(eventName: perform, content: _content)
        }
    }
}

private struct OnAppearModifierBody<Content: View>: View {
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

        content.onAppear(of: activeNode, id: true, isFrozen: frozen) {
            guard let activeNode, let activeSession else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detailJSON: "{}")
        }
    }
}
