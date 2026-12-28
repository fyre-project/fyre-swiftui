import SwiftUI
/// Makes each view in a stack a place at which scrolling can stop, for example with `scrollTargetBehavior(.viewAligned)`. `isEnabled: false` turns
/// that off.
///
/// ```vml
/// <ScrollView style="scrollTargetBehavior(.viewAligned)">
///     <LazyVStack style="scrollTargetLayout()">
///         <Text>Monday</Text>
///         <Text>Tuesday</Text>
///     </LazyVStack>
/// </ScrollView>
/// ```
enum ScrollTargetLayoutModifier: @unchecked Sendable {
    case scrollTargetLayout(isEnabled: Bool)
}

extension ScrollTargetLayoutModifier: RuntimeViewModifier {
    static var baseName: String { "scrollTargetLayout" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isEnabled"],
            maxUnlabeled: 0,
            modifier: "ScrollTargetLayoutModifier"
        )
        let isEnabled: Bool = try syntax.parseDefaultArgument(
            named: "isEnabled",
            default: true,
            modifier: "ScrollTargetLayoutModifier"
        )
        self = .scrollTargetLayout(isEnabled: isEnabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .scrollTargetLayout(isEnabled: let isEnabled):
            _content.scrollTargetLayout(isEnabled: isEnabled)
        }
    }
}
