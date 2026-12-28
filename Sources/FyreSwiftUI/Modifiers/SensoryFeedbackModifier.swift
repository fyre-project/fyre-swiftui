import SwiftUI
import FyreBridge

/// Lets people feel or hear something when the page changes an attribute. `trigger` is the name of that attribute.
///
/// ```vml
/// <Button count="3" style="sensoryFeedback(.success, trigger: count)">Add to Cart</Button>
/// ```
///
/// Others are `.warning`, `.error`, `.selection`, `.increase`, `.decrease`, `.start`, `.stop`, `.alignment`, `.levelChange`, `.pathComplete`, and
/// `.impact` or `.impact(weight: .heavy, intensity: 0.5)`. For a control of its own, a page has `.press(.button)`, `.selection(.on)` and
/// `.release(.slider)`.
enum SensoryFeedbackModifier: @unchecked Sendable {
    case sensoryFeedback(SensoryFeedback, attributeName: String)
}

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
