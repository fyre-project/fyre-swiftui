import SwiftUI
import FyreBridge

/// Modifier for adding an accessibility scroll action to the view.
enum AccessibilityScrollActionModifier: @unchecked Sendable {
    case accessibilityScrollAction(String)
}

extension AccessibilityScrollActionModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityScrollAction" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AccessibilityScrollActionModifier")
        let handler = try syntax.unlabeledArgument(at: 0).map {
            try FyreEventName($0, modifier: "AccessibilityScrollActionModifier").rawValue
        } ?? "accessibilityScroll"
        self = .accessibilityScrollAction(handler)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .accessibilityScrollAction(let handler):
            AccessibilityScrollActionBody(content: _content, eventName: handler)
        }
    }
}

private struct AccessibilityScrollActionBody<Content: View>: View {
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    let content: Content
    let eventName: String

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content.accessibilityScrollAction { edge in
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            let edgeValue: String
            switch edge {
            case .top:
                edgeValue = "top"
            case .bottom:
                edgeValue = "bottom"
            case .leading:
                edgeValue = "leading"
            case .trailing:
                edgeValue = "trailing"
            }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detailJSON: "\"\(edgeValue)\"",
                isFromUser: true
            )
        }
    }
}
