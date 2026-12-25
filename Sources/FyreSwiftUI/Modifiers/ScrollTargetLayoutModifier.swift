import SwiftUI
/// Modifier for enabling scroll target layout behavior.
///
/// Usage:
/// ```html
/// <lazyvstack modifiers="scrollTargetLayout()">...</lazyvstack>
/// <lazyvstack modifiers="scrollTargetLayout(isEnabled: true)">...</lazyvstack>
/// <lazyvstack modifiers="scrollTargetLayout(isEnabled: false)">...</lazyvstack>
/// ```
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
enum ScrollTargetLayoutModifier: @unchecked Sendable {
    case scrollTargetLayout(isEnabled: Bool)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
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
