import SwiftUI
import FyreBridge

/// Connects the position of the scroll view inside with an attribute: `scrollPosition(id: attr(row), anchor: .top)`.
///
/// The page scrolls to a row by writing its `id` into the attribute. When the user scrolls, the element gets a `change`
/// event with the `id` of the row that is at the anchor. On OS 27.0, SwiftUI does not know this row if people can reorder
/// the rows.
public enum ScrollPositionModifier: @unchecked Sendable {
    case scrollPosition(id: NodeAttributeReference<String?>, anchor: UnitPoint?)
}

extension ScrollPositionModifier: RuntimeViewModifier {
    public static var baseName: String { "scrollPosition" }
    public static var attributeReferences: [String] { ["id"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "ScrollPositionModifier"
        try syntax.validateArguments(allowedLabels: ["id", "anchor"], maxUnlabeled: 0, modifier: modifier)
        guard let argument = syntax.argument(named: "id") else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "id")
        }
        guard let id = NodeAttributeReference<String?>(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "id", reason: "expected an attr(name) reference"
            )
        }
        self = .scrollPosition(id: id, anchor: try syntax.parseOptionalArgument(named: "anchor", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .scrollPosition(let id, let anchor):
            ScrollPositionBody(id: id, anchor: anchor, content: content)
        }
    }
}

private struct ScrollPositionBody<Content: View>: View {
    let id: NodeAttributeReference<String?>
    let anchor: UnitPoint?
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        if let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            content.environment(\.fyreRowPosition, FyreRowPosition(row: id.text(on: node), anchor: anchor) { row in
                let detail = ["attribute": id.attributeName, "value": row]
                session.dispatchCustomEvent(node.id, name: "change", detail: detail)
            })
        } else {
            content
        }
    }
}

/// What a `scrollPosition(id:)` in the style of a page says. `FyreScrollContainer` carries it out, because SwiftUI only
/// follows the `scrollPosition` that is nearest to the scroll view.
struct FyreRowPosition {
    /// The `id` of the row that the page wants to see.
    let row: String?
    let anchor: UnitPoint?
    /// Tells the page which row is there now.
    let tell: (String) -> Void
}

extension EnvironmentValues {
    @Entry var fyreRowPosition: FyreRowPosition?
}
