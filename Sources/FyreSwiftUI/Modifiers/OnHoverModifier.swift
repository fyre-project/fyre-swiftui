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

#if os(macOS)
/// SwiftUI only tells of the pointer over a table row on a Mac.
extension OnHoverModifier: FyreElementModifier {
    static var tagNames: [String] { ["TableRow"] }
}
#endif

extension OnHoverModifier {
    /// Tells the engine and the page that the pointer has come over an element, or has left it.
    @MainActor
    static func report(
        _ isHovering: Bool, as event: String?, of node: FyreNode, in session: FyreTabSession, isFrozen: Bool
    ) {
        guard !session.drops(event ?? "hover", of: node, if: isFrozen) else { return }
        session.setHover(node.id, isHovering: isHovering)
        if let event {
            session.dispatchCustomEvent(node.id, name: event, detail: ["isHovering": isHovering])
        }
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
            guard let activeNode, let activeSession else { return }
            OnHoverModifier.report(isHovering, as: eventName, of: activeNode, in: activeSession, isFrozen: frozen)
        }
    }
}
#endif
