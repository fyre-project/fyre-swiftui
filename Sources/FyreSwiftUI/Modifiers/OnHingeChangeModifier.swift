import SwiftUI
import FyreBridge

#if canImport(SwiftUI, _version: 8.1)
/// Says when the hinge of a folding iPhone moves: `style="onHingeChange(hingeMoved)"`, or with
/// `isEnabled: false`. The detail has `oldContext` and `newContext`, each with `hinge`: `null`, or its `status`
/// (`closed`, `partiallyOpen` or `fullyOpen`) and `angle` in degrees.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
enum OnHingeChangeModifier: Sendable {
    case onHingeChange(isEnabled: Bool, action: String)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension OnHingeChangeModifier: RuntimeViewModifier {
    static var baseName: String { "onHingeChange" }

    init(syntax: ModifierCall) throws {
        let modifier = "OnHingeChangeModifier"
        // The action may come after `isEnabled:`, as in SwiftUI.
        try syntax.validateArguments(
            allowedLabels: ["isEnabled", "action"],
            maxUnlabeled: syntax.argument(named: "isEnabled") == nil ? 1 : 2,
            modifier: modifier
        )
        let actions = syntax.arguments.filter { $0.label == nil || $0.label == "action" }
        guard actions.count <= 1 else {
            throw ModifierParseError.unexpectedArgumentCount(
                modifier: modifier, expected: [0, 1], found: actions.count
            )
        }
        self = .onHingeChange(
            isEnabled: try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: modifier),
            action: try actions.first.map { try FyreEventName($0, modifier: modifier).rawValue } ?? "hingeChange"
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .onHingeChange(let isEnabled, let action):
            content.modifier(HingeEvents(isEnabled: isEnabled, name: action))
        }
    }
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
private struct HingeEvents: ViewModifier {
    let isEnabled: Bool
    let name: String

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    func body(content: Content) -> some View {
        content.onHingeChange(isEnabled: isEnabled) { oldContext, newContext in
            guard let node = node ?? fyreContext.node, let session = session ?? fyreContext.session,
                  !session.drops(name, of: node, if: isFrozenSnapshot || fyreContext.isFrozenSnapshot)
            else { return }
            session.dispatchCustomEvent(
                node.id, name: name, detail: ["oldContext": detail(oldContext), "newContext": detail(newContext)]
            )
        }
    }

    private func detail(_ context: DeviceHingeContext) -> [String: Any] {
        guard let hinge = context.hinge else { return ["hinge": NSNull()] }
        let status = hinge.status == .closed ? "closed" : hinge.status == .fullyOpen ? "fullyOpen" : "partiallyOpen"
        return ["hinge": ["status": status, "angle": hinge.angle.degrees]]
    }
}
#endif
