import SwiftUI
import FyreBridge

/// Modifier for handling pasted string content.
#if os(iOS) || os(macOS)
@available(iOS 27.0, macOS 13.0, *)
public enum PasteDestinationModifier: @unchecked Sendable {
    case pasteDestination(action: String)
}

@available(iOS 27.0, macOS 13.0, *)
extension PasteDestinationModifier: RuntimeViewModifier {
    public static var baseName: String { "pasteDestination" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["action"],
            maxUnlabeled: 0,
            modifier: "PasteDestinationModifier"
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "PasteDestinationModifier").rawValue
        } ?? "itemPaste"
        self = .pasteDestination(action: action)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .pasteDestination(let action):
            PasteDestinationModifierBody(
                actionEvent: action,
                content: _content
            )
        }
    }
}

@available(iOS 27.0, macOS 13.0, *)
private struct PasteDestinationModifierBody<Content: View>: View {
    let actionEvent: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        content.pasteDestination(for: String.self) { items in
            guard !frozen, let activeNode, let activeSession else { return }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: actionEvent,
                detail: ["items": items],
                isFromUser: true
            )
        }
    }
}
#endif
