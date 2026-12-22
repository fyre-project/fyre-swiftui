import SwiftUI

#if !os(tvOS)

/// Says which event the page gets when people have moved items that are `reorderable()`.
///
/// A page writes `reorderContainer(move: moved)` around them, and `isEnabled: false` to stop the dragging. The event
/// has the moved `ids` and the id `before` which they go, which is missing at the end. It also has the `collection`
/// they go to, if it has a name. The client moves nothing: the page sends the new order. Only on OS 27.
@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ReorderContainerModifier: Sendable {
    case reorderContainer(move: String, isEnabled: Bool)
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ReorderContainerModifier: RuntimeViewModifier {
    public static var baseName: String { "reorderContainer" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["move", "isEnabled"], modifier: "ReorderContainerModifier")
        let move = try syntax.argument(named: "move").map {
            try FyreEventName($0, modifier: "ReorderContainerModifier").rawValue
        } ?? "move"
        let isEnabled = try syntax.parseDefaultArgument(
            named: "isEnabled", default: true, modifier: "ReorderContainerModifier"
        )
        self = .reorderContainer(move: move, isEnabled: isEnabled)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .reorderContainer(let move, let isEnabled):
            ReorderContainerBody(eventName: move, isEnabled: isEnabled, content: content)
        }
    }
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
private struct ReorderContainerBody<Content: View>: View {
    let eventName: String
    let isEnabled: Bool
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        content.reorderContainer(
            for: FyreNode.DisambiguatedChildNode.self,
            itemID: \.id,
            in: String.self,
            isEnabled: isEnabled
        ) { difference in
            var before: FyreRenderID?
            if case .before(let id) = difference.destination.position { before = id }
            send(eventName, ReorderContainerModifier.detail(
                moving: difference.sources,
                before: before,
                collectionID: difference.destination.collectionID
            ))
        }
    }
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ReorderContainerModifier {
    /// What the event says. An item is its `id` attribute, or the number of its node if it has none.
    static func detail(moving: [FyreRenderID], before: FyreRenderID?, collectionID: String) -> [String: Any] {
        func identifier(_ id: FyreRenderID) -> String {
            switch id {
            case .element(_, let explicitID, _): explicitID
            case .node(let nodeID, _): String(nodeID)
            case .navigationStack: "NavigationStack"
            }
        }
        var detail: [String: Any] = ["ids": moving.map(identifier)]
        detail["before"] = before.map(identifier)
        detail["collection"] = collectionID.isEmpty ? nil : collectionID
        return detail
    }
}
#endif
