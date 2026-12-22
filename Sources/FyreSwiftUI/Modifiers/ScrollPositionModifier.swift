import SwiftUI
import FyreBridge

/// Modifier for controlling scroll position in a ScrollView using unidirectional `attr(name)` reads
/// and upward `"change"` DOM events.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
public enum ScrollPositionModifier: @unchecked Sendable {
    /// scrollPosition(id: attr(scrollId))
    case idOnly(id: NodeAttributeReference<String?>)

    /// scrollPosition(id: attr(scrollId), anchor: .top)
    case idAnchor(id: NodeAttributeReference<String?>, anchor: UnitPoint?)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension ScrollPositionModifier: RuntimeViewModifier {
    public static var baseName: String { "scrollPosition" }
    public static var attributeReferences: [String] { ["id"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["id", "anchor"],
            maxUnlabeled: 0,
            modifier: "ScrollPositionModifier"
        )

        guard let idArg = syntax.argument(named: "id") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ScrollPositionModifier", argument: "id")
        }
        guard let idBinding = NodeAttributeReference<String?>(syntax: idArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "ScrollPositionModifier",
                argument: "id",
                reason: "expected an attr(name) reference"
            )
        }

        let anchor: UnitPoint? = try syntax.parseOptionalArgument(named: "anchor", modifier: "ScrollPositionModifier")
        if anchor != nil {
            self = .idAnchor(id: idBinding, anchor: anchor)
        } else {
            self = .idOnly(id: idBinding)
        }
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        ScrollPositionModifierBody(modifier: self, content: _content)
    }
}

/// Internal view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
private struct ScrollPositionModifierBody: View {
    let modifier: ScrollPositionModifier
    let content: ScrollPositionModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            switch modifier {
            case .idOnly(let id):
                let binding = frozen
                    ? Binding<String?>(get: { activeNode.attributeValue(for: id.attributeName) }, set: { _ in })
                    : id.changeBinding(node: activeNode, session: activeSession, isFromUser: false)
                content.scrollPosition(id: binding)
            case .idAnchor(let id, let anchor):
                let binding = frozen
                    ? Binding<String?>(get: { activeNode.attributeValue(for: id.attributeName) }, set: { _ in })
                    : id.changeBinding(node: activeNode, session: activeSession, isFromUser: false)
                content.scrollPosition(id: binding, anchor: anchor)
            }
        } else {
            content
        }
    }
}
