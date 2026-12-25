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
@MainActor
enum DigitalCrownRotationModifier: @unchecked Sendable {
    /// digitalCrownRotation(attr(crownValue))
    case attributeReference(NodeAttributeReference<Double>)
    case ranged(NodeAttributeReference<Double>, Limits)
    case detent(NodeAttributeReference<Double>, by: Double, Limits)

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
        try syntax.validateArguments(
            allowedLabels: isDetent ? labels.union(["detent"]) : labels, maxUnlabeled: isDetent ? 0 : 1, modifier: modifier
        )
        let reference = isDetent
            ? syntax.argument(named: "detent").flatMap { NodeAttributeReference<Double>(syntax: $0.expression) }
            : syntax.unlabeledArgument(at: 0).flatMap { NodeAttributeReference<Double>(syntax: $0.expression) }
        guard let reference else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "detent")
        }
        guard isDetent || syntax.arguments.count > 1 else {
            self = .attributeReference(reference)
            return
        }
        let limits = try Self.limits(syntax, modifier: modifier)
        guard isDetent else {
            self = .ranged(reference, limits)
            return
        }
        guard let stride = limits.stride else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "by")
        }
        self = .detent(reference, by: stride, limits)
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
            switch modifier {
            case .attributeReference(let reference):
                content.digitalCrownRotation(binding(reference))
            case .ranged(let reference, let limits):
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
                        isHapticFeedbackEnabled: limits.isHapticFeedbackEnabled
                    )
                }
            case .detent(let reference, let stride, let limits):
                content.digitalCrownRotation(
                    detent: binding(reference), from: limits.from, through: limits.through, by: stride,
                    sensitivity: limits.sensitivity, isContinuous: limits.isContinuous,
                    isHapticFeedbackEnabled: limits.isHapticFeedbackEnabled
                )
            }
        } else {
            content
        }
    }
}
#endif
