import SwiftUI
import FyreBridge

/// Modifier for handling accessibility zoom actions.
enum AccessibilityZoomActionModifier: @unchecked Sendable {
    case accessibilityZoomAction(String)
}

extension AccessibilityZoomActionModifier: RuntimeViewModifier {
    static var baseName: String { "accessibilityZoomAction" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AccessibilityZoomActionModifier")
        let handler = try syntax.unlabeledArgument(at: 0).map {
            try FyreEventName($0, modifier: "AccessibilityZoomActionModifier").rawValue
        } ?? "accessibilityZoom"
        self = .accessibilityZoomAction(handler)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .accessibilityZoomAction(let handler):
            AccessibilityZoomActionBody(content: _content, eventName: handler)
        }
    }
}

private struct AccessibilityZoomActionBody<Content: View>: View {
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
        content.accessibilityZoomAction { action in
            guard let activeNode, let activeSession, !activeSession.drops(eventName, of: activeNode, if: effectiveFrozen) else { return }
            let directionValue: String
            switch action.direction {
            case .zoomIn:
                directionValue = "zoomIn"
            case .zoomOut:
                directionValue = "zoomOut"
            @unknown default:
                directionValue = "unknown"
            }
            activeSession.dispatchCustomEvent(
                activeNode.id,
                name: eventName,
                detailJSON: "\"\(directionValue)\"",
                isFromUser: true
            )
        }
    }
}
