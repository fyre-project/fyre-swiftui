import SwiftUI
/// Says whether a scroll view gives way at its end: `.always`, only if its content is larger than the view with `.basedOnSize`, or `.automatic`.
/// Without `axes`, it counts for the vertical one.
///
/// ```vml
/// <ScrollView style="scrollBounceBehavior(.basedOnSize)">
///     <Text>High tide at 14:20</Text>
/// </ScrollView>
/// ```
enum ScrollBounceBehaviorModifier: @unchecked Sendable {
    case scrollBounceBehavior(ScrollBounceBehavior, axes: Axis.Set)
}

extension ScrollBounceBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "scrollBounceBehavior" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["axes"],
            maxUnlabeled: 1,
            modifier: "ScrollBounceBehaviorModifier"
        )
        guard let firstArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ScrollBounceBehaviorModifier", argument: "behavior")
        }
        guard let behavior = ScrollBounceBehavior(syntax: firstArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "ScrollBounceBehaviorModifier",
                argument: "behavior",
                reason: "could not parse '\(firstArg.expression.boundedDescription())' as ScrollBounceBehavior"
            )
        }
        let axes: Axis.Set = try syntax.parseDefaultArgument(
            named: "axes",
            default: [.vertical],
            modifier: "ScrollBounceBehaviorModifier"
        )
        self = .scrollBounceBehavior(behavior, axes: axes)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .scrollBounceBehavior(let behavior, axes: let axes):
            _content.scrollBounceBehavior(behavior, axes: axes)
        }
    }
}
