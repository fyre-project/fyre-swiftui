import SwiftUI

/// Says where scrolling stops: after a page with `.paging`, or at one of the elements inside of a `scrollTargetLayout()` with `.viewAligned`.
/// `limitBehavior: .alwaysByOne` goes on by one element at a time, however hard the user swipes.
///
/// ```vml
/// <ScrollView axes="horizontal" style="scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))">
///     <HStack style="scrollTargetLayout()">
///         <Text>Monday</Text>
///         <Text>Tuesday</Text>
///     </HStack>
/// </ScrollView>
/// ```
enum ScrollTargetBehaviorModifier: @unchecked Sendable {
    case scrollTargetBehavior(AnyScrollTargetBehavior)
}

extension ScrollTargetBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "scrollTargetBehavior" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "ScrollTargetBehaviorModifier"
        )
        guard let firstArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ScrollTargetBehaviorModifier", argument: "behavior")
        }
        guard let behavior = AnyScrollTargetBehavior(syntax: firstArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "ScrollTargetBehaviorModifier",
                argument: "behavior",
                reason: "could not parse '\(firstArg.expression.boundedDescription())' as ScrollTargetBehavior"
            )
        }
        self = .scrollTargetBehavior(behavior)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .scrollTargetBehavior(.paging):
            _content.scrollTargetBehavior(.paging)
        case .scrollTargetBehavior(.viewAligned(let behavior)):
            _content.scrollTargetBehavior(behavior)
        }
    }
}
