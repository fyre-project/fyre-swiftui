#if os(watchOS)
import SwiftUI
import FyreBridge

/// Modifier for tracking Digital Crown rotation on watchOS using unidirectional `attr(name)` reads
/// and upward `"change"` DOM events.
///
/// Usage:
/// ```html
/// <VStack crownValue="50" style="digitalCrownRotation(attr(crownValue), from: 0, through: 100)">
///     <Text>Crown: 50</Text>
/// </VStack>
/// ```
///
/// With `from:` and `through:`, it can have `by:`, `sensitivity:`, `isContinuous:` and
/// `isHapticFeedbackEnabled:`. `digitalCrownRotation(detent: attr(crownValue), from: 0, through: 100, by: 10)`
/// gives the value of the last detent.
///
/// `onChange:` names an event for each turn, with its `offset` and `velocity`, and `onIdle:` one for when the crown stops.
/// As in SwiftUI, they do not come with `by:` without `detent:`.
@MainActor
enum DigitalCrownRotationModifier: @unchecked Sendable {
    /// digitalCrownRotation(attr(crownValue))
    case attributeReference(NodeAttributeReference<Double>, Events)
    case ranged(NodeAttributeReference<Double>, Limits, Events)
    case detent(NodeAttributeReference<Double>, by: Double, Limits, Events)

    struct Events: Sendable {
        let onChange: String?
        let onIdle: String?
    }

    struct Limits: Sendable {
        let from: Double
        let through: Double
        let stride: Double?
        let sensitivity: DigitalCrownRotationalSensitivity
        let isContinuous: Bool
        let isHapticFeedbackEnabled: Bool
    }
}

extension DigitalCrownRotationModifier: RuntimeViewModifier {
    static var baseName: String { "digitalCrownRotation" }
    static var attributeReferences: [String] { ["0", "detent"] }

    init(syntax: ModifierCall) throws {
        let modifier = "DigitalCrownRotationModifier"
        let isDetent = syntax.argument(named: "detent") != nil
        let labels: Set<String> = ["from", "through", "by", "sensitivity", "isContinuous", "isHapticFeedbackEnabled"]
        let allowedLabels = labels.union(["onChange", "onIdle"])
        try syntax.validateArguments(
            allowedLabels: isDetent ? allowedLabels.union(["detent"]) : allowedLabels,
            maxUnlabeled: isDetent ? 0 : 1, modifier: modifier
        )
        let reference = isDetent
            ? syntax.argument(named: "detent").flatMap { NodeAttributeReference<Double>(syntax: $0.expression) }
            : syntax.unlabeledArgument(at: 0).flatMap { NodeAttributeReference<Double>(syntax: $0.expression) }
        guard let reference else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "detent")
        }
        let events = Events(
            onChange: try syntax.argument(named: "onChange").map { try FyreEventName($0, modifier: modifier).rawValue },
            onIdle: try syntax.argument(named: "onIdle").map { try FyreEventName($0, modifier: modifier).rawValue }
        )
        guard isDetent || syntax.arguments.contains(where: { labels.contains($0.label ?? "") }) else {
            self = .attributeReference(reference, events)
            return
        }
        let limits = try Self.limits(syntax, modifier: modifier)
        guard isDetent else {
            guard limits.stride == nil || (events.onChange == nil && events.onIdle == nil) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "by", reason: "SwiftUI has no `by:` with `onChange:` or `onIdle:` without `detent:`"
                )
            }
            self = .ranged(reference, limits, events)
            return
        }
        guard let stride = limits.stride else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "by")
        }
        self = .detent(reference, by: stride, limits, events)
    }

    private nonisolated static func limits(_ syntax: ModifierCall, modifier: String) throws -> Limits {
        func number(_ label: String) throws -> Double {
            guard let argument = syntax.argument(named: label) else {
                throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label)
            }
            guard let number = Double(finiteSyntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: label, reason: "expected a number")
            }
            return number
        }
        let from = try number("from")
        let through = try number("through")
        guard from <= through else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "through", reason: "less than `from`")
        }
        var stride: Double?
        if let argument = syntax.argument(named: "by"), !argument.expression.isNil {
            stride = try number("by")
        }
        if let stride, stride <= 0 {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "by", reason: "must be more than 0")
        }
        var sensitivity = DigitalCrownRotationalSensitivity.high
        if let argument = syntax.argument(named: "sensitivity") {
            switch argument.expression.memberName(allowingBase: "DigitalCrownRotationalSensitivity") {
            case "low": sensitivity = .low
            case "medium": sensitivity = .medium
            case "high": sensitivity = .high
            default:
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "sensitivity", reason: "expected .low, .medium or .high"
                )
            }
        }
        return Limits(
            from: from, through: through, stride: stride, sensitivity: sensitivity,
            isContinuous: try syntax.parseDefaultArgument(named: "isContinuous", default: false, modifier: modifier),
            isHapticFeedbackEnabled: try syntax.parseDefaultArgument(
                named: "isHapticFeedbackEnabled", default: true, modifier: modifier
            )
        )
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        DigitalCrownRotationModifierBody(modifier: self, content: _content)
    }
}

/// Internal view that resolves `NodeAttributeReference` to a one-way SwiftUI `Binding`.
private struct DigitalCrownRotationModifierBody: View {
    let modifier: DigitalCrownRotationModifier
    let content: DigitalCrownRotationModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if let activeNode, let activeSession {
            let binding = { (reference: NodeAttributeReference<Double>) in
                reference.changeBinding(node: activeNode, session: activeSession).readOnly(effectiveFrozen)
            }
            let send = { (name: String?, detail: [String: Any]) in
                guard let name, !activeSession.drops(name, of: activeNode, if: effectiveFrozen) else { return }
                activeSession.dispatchCustomEvent(activeNode.id, name: name, detail: detail, isFromUser: true, isPress: false)
            }
            let onChange = { (events: DigitalCrownRotationModifier.Events) in
                { (turn: DigitalCrownEvent) in send(events.onChange, ["offset": turn.offset, "velocity": turn.velocity]) }
            }
            let onIdle = { (events: DigitalCrownRotationModifier.Events) in
                { send(events.onIdle, [:]) }
            }
            switch modifier {
            case .attributeReference(let reference, let events):
                content.digitalCrownRotation(binding(reference), onChange: onChange(events), onIdle: onIdle(events))
            case .ranged(let reference, let limits, let events):
                if let stride = limits.stride {
                    content.digitalCrownRotation(
                        binding(reference), from: limits.from, through: limits.through, by: stride,
                        sensitivity: limits.sensitivity, isContinuous: limits.isContinuous,
                        isHapticFeedbackEnabled: limits.isHapticFeedbackEnabled
                    )
                } else {
                    content.digitalCrownRotation(
                        binding(reference), from: limits.from, through: limits.through,
                        sensitivity: limits.sensitivity, isContinuous: limits.isContinuous,
                        isHapticFeedbackEnabled: limits.isHapticFeedbackEnabled,
                        onChange: onChange(events), onIdle: onIdle(events)
                    )
                }
            case .detent(let reference, let stride, let limits, let events):
                content.digitalCrownRotation(
                    detent: binding(reference), from: limits.from, through: limits.through, by: stride,
                    sensitivity: limits.sensitivity, isContinuous: limits.isContinuous,
                    isHapticFeedbackEnabled: limits.isHapticFeedbackEnabled,
                    onChange: onChange(events), onIdle: onIdle(events)
                )
            }
        } else {
            content
        }
    }
}
#endif
