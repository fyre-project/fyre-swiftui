import SwiftUI
import FyreBridge

/// Sends events to the page while people make a gesture. Without `onChanged` or `onEnded`, it sends nothing.
///
/// ```vml
/// <Circle style="fill(.red).frame(width: 40, height: 40).gesture(DragGesture().onChanged(moving).onEnded(moved))" />
/// <Text style="gesture(TapGesture(count: 2).onEnded(doubleTapped))">Tap twice</Text>
///
/// <!-- Two gestures at once, one after the other, and only one of the two -->
/// <Image systemName="map" style="gesture(MagnifyGesture().simultaneously(with: RotateGesture()).onChanged(turning))" />
/// <Text style="gesture(LongPressGesture().sequenced(before: DragGesture().onEnded(rowMoved)))">Hold, then drag</Text>
/// <Text style="gesture(TapGesture().exclusively(before: LongPressGesture()).onEnded(tappedOrHeld))">Tap or hold</Text>
/// ```
///
/// `including: .gesture` leaves out the gestures of what is inside, and `isEnabled: false` turns this one off.
///
/// ```javascript
/// circle.addEventListener("moving", (event) => {
///     console.log(event.detail.location.x, event.detail.location.y);
/// });
/// ```
enum GestureModifier: @unchecked Sendable {
    case gesture(ParsedGesture, including: GestureMask, isEnabled: Bool)
}

extension GestureModifier: RuntimeViewModifier {
    static var baseName: String { "gesture" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["including", "isEnabled"], maxUnlabeled: 1, modifier: "GestureModifier")
        if let argument = syntax.unlabeledArgument(at: 0) {
            try ParsedGesture.checkCallbackNames(in: argument.expression, modifier: "GestureModifier")
        }
        guard let gesture = syntax.unlabeledArgument(at: 0).flatMap({ ParsedGesture(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "GestureModifier", argument: "gesture")
        }
        let including: GestureMask = try syntax.parseDefaultArgument(named: "including", default: .all, modifier: "GestureModifier")
        let isEnabled: Bool = try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: "GestureModifier")
        self = .gesture(gesture, including: including, isEnabled: isEnabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .gesture(let gesture, let including, let isEnabled):
            GestureModifierBody(
                gesture: gesture,
                including: including,
                isEnabled: isEnabled,
                content: _content
            )
        }
    }
}

private struct GestureModifierBody<Content: View>: View {
    let gesture: ParsedGesture
    let including: GestureMask
    let isEnabled: Bool
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if let activeNode, let activeSession {
            // Keep a single view branch when toggling `isEnabled` or frozen state so
            // child SwiftUI `@State` is never destroyed by `_ConditionalContent` flips.
            let effectiveMask: GestureMask = (isEnabled && !effectiveFrozen) ? including : .subviews
            content.gesture(
                gesture.makeGesture(node: activeNode, session: activeSession),
                including: effectiveMask
            )
        } else {
            content
        }
    }
}
