import SwiftUI
import FyreBridge

/// Modifier for handling hover state changes on views.
/// Reports hover transitions to `FyreTabSession.setHover` and optionally dispatches a named custom event.
enum OnHoverModifier: @unchecked Sendable {
    case onHover(perform: String?)
}

extension OnHoverModifier: RuntimeViewModifier {
    static var baseName: String { "onHover" }

    init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(
            allowedLabels: ["perform"],
            maxUnlabeled: 0,
            modifier: "OnHoverModifier"
        )
        let perform: String?
        if let arg = syntax.argument(named: "perform") {
            if arg.expression.isNil {
                perform = nil
            } else {
                perform = try FyreEventName(arg, modifier: "OnHoverModifier").rawValue
            }
        } else {
            perform = nil
        }
        self = .onHover(perform: perform)
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "OnHoverModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        switch self {
        case .onHover(let perform):
            OnHoverModifierBody(eventName: perform, content: _content)
        }
        #else
        _content
        #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
/// Helper view that reports hover state via `FyreTabSession` and dispatches a custom event if named.
private struct OnHoverModifierBody<Content: View>: View {
    let eventName: String?
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content.onHover { isHovering in
            guard let activeNode, let activeSession, !activeSession.drops(eventName ?? "hover", of: activeNode, if: frozen) else { return }
            activeSession.setHover(activeNode.id, isHovering: isHovering)
            if let eventName {
                activeSession.dispatchCustomEvent(
                    activeNode.id,
                    name: eventName,
                    detail: ["isHovering": isHovering]
                )
            }
        }
    }
}
#endif
