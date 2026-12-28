import SwiftUI

#if os(visionOS)

/// Lets several views light up together when the person looks at one of them:
/// `hoverEffectGroup()`, or `hoverEffectGroup(id: "card", in: cards, behavior: .followsGroup)`,
/// where `cards` is the id of a `<NamespaceContext>`. `hoverEffectGroup(.systemOverlays)` joins the group of the system, such as
/// the handle below a window.
enum HoverEffectGroupModifier: @unchecked Sendable {
    case implicit
    case named(id: String?, namespace: String, behavior: HoverEffectGroup.Behavior)
    case group(HoverEffectGroupReference?)
}

extension HoverEffectGroupModifier: RuntimeViewModifier {
    static var baseName: String { "hoverEffectGroup" }

    init(syntax: ModifierCall) throws {
        let modifier = "HoverEffectGroupModifier"
        try syntax.validateArguments(allowedLabels: ["id", "in", "behavior"], maxUnlabeled: 1, modifier: modifier)
        guard !syntax.arguments.isEmpty else {
            self = .implicit
            return
        }
        if let argument = syntax.unlabeledArgument(at: 0) {
            try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
            let group = argument.expression.isNil ? nil : try HoverEffectGroupReference(syntax: argument.expression, modifier: modifier)
            guard argument.expression.isNil || group != nil else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "group", reason: "expected .systemOverlays or HoverEffectGroup(…)"
                )
            }
            self = .group(group)
            return
        }
        guard let namespace = try syntax.namespaceName("in", modifier: modifier) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "in")
        }
        let id: String? = try syntax.parseOptionalArgument(named: "id", modifier: modifier)
        let behavior = try HoverEffectGroup.Behavior.parse(syntax, modifier: modifier)
        self = .named(id: id, namespace: namespace, behavior: behavior)
    }

    func body(content: Content) -> some View {
        switch self {
        case .implicit:
            content.hoverEffectGroup()
        case let .named(id, namespace, behavior):
            NamedHoverEffectGroupBody(id: id, namespaceName: namespace, behavior: behavior, content: content)
        case .group(let group):
            HoverEffectGroupBody(group: group, content: content)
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

private struct HoverEffectGroupBody<Content: View>: View {
    let group: HoverEffectGroupReference?
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View { content.hoverEffectGroup(group?.group(in: namespaces)) }
}

/// A group that a page writes, such as `HoverEffectGroup(id: "card", in: cards)`, `HoverEffectGroup(cards)` or `.systemOverlays`,
/// which can have another `.behavior(.followsGroup)`.
struct HoverEffectGroupReference: Sendable {
    let id: String?
    /// `nil` for the group of the system.
    let namespace: String?
    let behavior: HoverEffectGroup.Behavior?

    init?(syntax: ModifierExpr, modifier: String) throws {
        if syntax.memberName(allowingBase: "HoverEffectGroup") == "systemOverlays" {
            (id, namespace, behavior) = (nil, nil, nil)
            return
        }
        if case .call(let call) = syntax, case .member(let base?, "behavior") = call.callee {
            guard let group = try Self(syntax: base, modifier: modifier), call.arguments.count == 1,
                  let behavior = call.unlabeledArgument(at: 0).flatMap({ HoverEffectGroup.Behavior(syntax: $0.expression) }) else { return nil }
            (id, namespace, self.behavior) = (group.id, group.namespace, behavior)
            return
        }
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
        guard let namespace else { return behavior.map(HoverEffectGroup.systemOverlays.behavior) ?? .systemOverlays }
        return namespaces[namespace].map { HoverEffectGroup(id: id, in: $0, behavior: behavior ?? .activatesGroup) }
    }
}

extension HoverEffectGroup.Behavior: SyntaxConvertible {
    static func parse(_ syntax: ModifierCall, modifier: String) throws -> Self {
        try syntax.parseDefaultArgument(named: "behavior", default: .activatesGroup, modifier: modifier)
    }

    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "HoverEffectGroup.Behavior") {
        case "activatesGroup": self = .activatesGroup
        case "followsGroup": self = .followsGroup
        case "ignoresGroup": self = .ignoresGroup
        case "preservesGroup":
            self = .preservesGroup
        default: return nil
        }
    }
}
#endif
