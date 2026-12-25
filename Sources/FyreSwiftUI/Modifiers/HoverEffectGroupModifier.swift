import SwiftUI

#if os(visionOS)

/// Lets several views light up together when the person looks at one of them:
/// `hoverEffectGroup()`, or `hoverEffectGroup(id: "card", in: cards, behavior: .followsGroup)`,
/// where `cards` is the id of a `<NamespaceContext>`.
public enum HoverEffectGroupModifier: @unchecked Sendable {
    case implicit
    case named(id: String?, namespace: String, behavior: HoverEffectGroup.Behavior)
}

extension HoverEffectGroupModifier: RuntimeViewModifier {
    public static var baseName: String { "hoverEffectGroup" }

    public init(syntax: ModifierCall) throws {
        let modifier = "HoverEffectGroupModifier"
        try syntax.validateArguments(allowedLabels: ["id", "in", "behavior"], maxUnlabeled: 0, modifier: modifier)
        guard !syntax.arguments.isEmpty else {
            self = .implicit
            return
        }
        guard let namespace = try syntax.namespaceName("in", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "in")
        }
        let id: String? = try syntax.parseOptionalArgument(named: "id", modifier: modifier)
        let behavior = try HoverEffectGroup.Behavior.parse(syntax, modifier: modifier)
        self = .named(id: id, namespace: namespace, behavior: behavior)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .implicit:
            content.hoverEffectGroup()
        case let .named(id, namespace, behavior):
            NamedHoverEffectGroupBody(id: id, namespaceName: namespace, behavior: behavior, content: content)
        }
    }
}

private struct NamedHoverEffectGroupBody<Content: View>: View {
    let id: String?
    let namespaceName: String
    let behavior: HoverEffectGroup.Behavior
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        if let namespace = namespaces[namespaceName] {
            content.hoverEffectGroup(id: id, in: namespace, behavior: behavior)
        } else {
            content
        }
    }
}

/// A group that a page writes, such as `HoverEffectGroup(id: "card", in: cards)` or `HoverEffectGroup(cards)`.
public struct HoverEffectGroupReference: Sendable {
    let id: String?
    let namespace: String
    let behavior: HoverEffectGroup.Behavior

    init?(syntax: ModifierExpr, modifier: String) throws {
        guard case .call(let call) = syntax, call.callee.identifierName == "HoverEffectGroup" else { return nil }
        if let first = call.unlabeledArgument(at: 0) {
            try call.validateArguments(allowedLabels: ["behavior"], maxUnlabeled: 1, modifier: modifier)
            guard let name = first.expression.identifierName ?? String(syntax: first.expression) else { return nil }
            (id, namespace) = (nil, name)
        } else {
            try call.validateArguments(allowedLabels: ["id", "in", "behavior"], modifier: modifier)
            guard let name = try call.namespaceName("in", modifier: modifier) else { return nil }
            namespace = name
            id = try call.parseOptionalArgument(named: "id", modifier: modifier)
        }
        behavior = try HoverEffectGroup.Behavior.parse(call, modifier: modifier)
    }

    func group(in namespaces: [String: Namespace.ID]) -> HoverEffectGroup? {
        namespaces[namespace].map { HoverEffectGroup(id: id, in: $0, behavior: behavior) }
    }
}

extension HoverEffectGroup.Behavior: SyntaxConvertible {
    static func parse(_ syntax: ModifierCall, modifier: String) throws -> Self {
        try syntax.parseDefaultArgument(named: "behavior", default: .activatesGroup, modifier: modifier)
    }

    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "HoverEffectGroup.Behavior") {
        case "activatesGroup": self = .activatesGroup
        case "followsGroup": self = .followsGroup
        case "ignoresGroup": self = .ignoresGroup
        case "preservesGroup":
            guard #available(visionOS 26.0, *) else { return nil }
            self = .preservesGroup
        default: return nil
        }
    }
}
#endif
