import SwiftUI

#if os(tvOS)

/// The page buttons of the remote count a number up and down: `pageCommand(value: attr(page), in: 1...9, step: 2)`.
///
/// The page keeps the number. The element gets a `change` event with the new one.
public enum PageCommandModifier: @unchecked Sendable {
    case pageCommand(value: NodeAttributeReference<Int>, bounds: ClosedRange<Int>, step: Int)
}

extension PageCommandModifier: RuntimeViewModifier {
    public static var baseName: String { "pageCommand" }
    public static var attributeReferences: [String] { ["value"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "PageCommandModifier"
        try syntax.validateArguments(allowedLabels: ["value", "in", "step"], modifier: modifier)
        guard let value = syntax.argument(named: "value").flatMap({
            NodeAttributeReference<Int>(syntax: $0.expression)
        }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "value")
        }
        guard let bounds: ClosedRange<Int> = try syntax.parseOptionalArgument(named: "in", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "in")
        }
        let step = try syntax.parseDefaultArgument(named: "step", default: 1, modifier: modifier)
        guard step > 0 else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "step", reason: "expected a number above 0"
            )
        }
        self = .pageCommand(value: value, bounds: bounds, step: step)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .pageCommand(let value, let bounds, let step):
            PageCommandBody(value: value, bounds: bounds, step: step, content: content)
        }
    }
}

private struct PageCommandBody<Content: View>: View {
    let value: NodeAttributeReference<Int>
    let bounds: ClosedRange<Int>
    let step: Int
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        if let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            let binding = value.changeBinding(node: node, session: session).readOnly(frozen)
            content.pageCommand(value: binding, in: bounds, step: step)
        } else {
            content
        }
    }
}
#endif
