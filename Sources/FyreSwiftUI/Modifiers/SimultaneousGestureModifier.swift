import SwiftUI
import FyreBridge

/// A `gesture` that works at the same time as those of what is inside. Here, both the page and the button hear a tap.
///
/// ```vml
/// <HStack style="simultaneousGesture(TapGesture().onEnded(rowTapped))">
///     <Text>Order 42</Text>
///     <Button>Track</Button>
/// </HStack>
/// ```
///
/// It takes the same gestures as `gesture`, and also `including` and `isEnabled`.
enum SimultaneousGestureModifier: @unchecked Sendable {
    case simultaneousGesture(ParsedGesture, including: GestureMask, isEnabled: Bool)
}

extension SimultaneousGestureModifier: RuntimeViewModifier {
    static var baseName: String { "simultaneousGesture" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["including", "isEnabled"],
            maxUnlabeled: 1,
            modifier: "SimultaneousGestureModifier"
        )
        guard let gestureArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SimultaneousGestureModifier", argument: "gesture")
        }
        if let argument = syntax.unlabeledArgument(at: 0) {
            try ParsedGesture.checkCallbackNames(in: argument.expression, modifier: "SimultaneousGestureModifier")
        }
        guard let gesture = ParsedGesture(syntax: gestureArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SimultaneousGestureModifier",
                argument: "gesture",
                reason: "could not parse '\(gestureArg.expression.boundedDescription())' as Gesture"
            )
        }
        let including: GestureMask = try syntax.parseDefaultArgument(
            named: "including",
            default: .all,
            modifier: "SimultaneousGestureModifier"
        )
        let isEnabled: Bool = try syntax.parseDefaultArgument(
            named: "isEnabled",
            default: true,
            modifier: "SimultaneousGestureModifier"
        )
        self = .simultaneousGesture(gesture, including: including, isEnabled: isEnabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .simultaneousGesture(let gesture, let including, let isEnabled):
            SimultaneousGestureModifierBody(
                gesture: gesture,
                including: including,
                isEnabled: isEnabled,
                content: _content
            )
        }
    }
}

private struct SimultaneousGestureModifierBody<Content: View>: View {
    let gesture: ParsedGesture
    let including: GestureMask
    let isEnabled: Bool
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        if let activeNode, let activeSession {
            // Keep the same structural view branch when `isEnabled` toggles so child `@State` survives.
            content.simultaneousGesture(
                gesture.makeGesture(node: activeNode, session: activeSession),
                including: (!frozen && isEnabled) ? including : .subviews
            )
        } else {
            content
        }
    }
}
