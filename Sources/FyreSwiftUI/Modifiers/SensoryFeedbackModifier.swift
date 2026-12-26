import SwiftUI
import FyreBridge

/// Modifier for playing haptic/audio feedback when a trigger value changes.
///
/// Usage:
/// ```html
/// <!-- Play success feedback when "count" attribute changes -->
/// <button modifiers="sensoryFeedback(.success, trigger: count)">
///     <text template="label">Tap me</text>
/// </button>
///
/// <!-- Play impact feedback with custom weight -->
/// <vstack modifiers="sensoryFeedback(.impact(weight: .heavy), trigger: state)">
/// ```
///
/// The `trigger` parameter should be an identifier that corresponds to an attribute
/// on the element. When that attribute's value changes, the feedback will play.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
enum SensoryFeedbackModifier: @unchecked Sendable {
    case sensoryFeedback(SensoryFeedback, attributeName: String)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension SensoryFeedbackModifier: RuntimeViewModifier {
    static var baseName: String { "sensoryFeedback" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["trigger"],
            maxUnlabeled: 1,
            modifier: "SensoryFeedbackModifier"
        )

        guard let feedbackArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SensoryFeedbackModifier", argument: "feedback")
        }

        // Validate finite, non-negative intensity on `.impact(...)` across all platforms.
        try Self.validateFeedbackExpression(feedbackArg.expression)

        guard let triggerArg = syntax.argument(named: "trigger") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SensoryFeedbackModifier", argument: "trigger")
        }

        guard let attributeName = triggerArg.expression.identifierName, !attributeName.isEmpty else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SensoryFeedbackModifier",
                argument: "trigger",
                reason: "trigger must be an attribute identifier"
            )
        }

        guard let feedback = SensoryFeedback(syntax: feedbackArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SensoryFeedbackModifier",
                argument: "feedback",
                reason: "could not parse '\(feedbackArg.expression.boundedDescription())' as SensoryFeedback"
            )
        }
        self = .sensoryFeedback(feedback, attributeName: attributeName)
    }

    private static func validateFeedbackExpression(_ syntax: ModifierExpr) throws {
        if case .call(let call) = syntax,
           let calleeName = call.callee.memberName(allowingBase: "SensoryFeedback"),
           calleeName == "impact" {
            if let intensityArg = call.argument(named: "intensity") {
                guard let intensity = Double(nonNegativeFiniteSyntax: intensityArg.expression),
                      intensity <= 1.0 else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "SensoryFeedbackModifier",
                        argument: "intensity",
                        reason: "intensity must be a finite Double in 0...1"
                    )
                }
            }
        }
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .sensoryFeedback(let feedback, let attributeName):
            SensoryFeedbackModifierBody(feedback: feedback, attributeName: attributeName, content: _content)
        }
    }
}

/// Helper view that reads the attribute value from the node environment
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, visionOS 26.0, *)
private struct SensoryFeedbackModifierBody<Content: View>: View {
    private struct Trigger: Equatable {
        let nodeID: FyreNodeID?
        let value: String
    }

    let feedback: SensoryFeedback
    let attributeName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        // A page that comes back with another value gives no feedback, like a new one.
        let nodeID = isFrozenSnapshot || fyreContext.isFrozenSnapshot ? nil : activeNode?.id
        let trigger = Trigger(nodeID: nodeID, value: activeNode?.attributes[attributeName] ?? "")

        content.sensoryFeedback(feedback, trigger: trigger) { old, new in
            new.nodeID != nil && old.nodeID == new.nodeID
        }
    }
}
