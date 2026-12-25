import SwiftUI
/// Modifier for disabling scroll clipping.
///
/// Usage:
/// ```html
/// <scrollview modifiers="scrollClipDisabled()">...</scrollview>
/// <scrollview modifiers="scrollClipDisabled(true)">...</scrollview>
/// <scrollview modifiers="scrollClipDisabled(false)">...</scrollview>
/// ```
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
enum ScrollClipDisabledModifier: @unchecked Sendable {
    case scrollClipDisabled(Bool)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension ScrollClipDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "scrollClipDisabled" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "ScrollClipDisabledModifier"
        )
        let disabled: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "disabled",
            default: true,
            modifier: "ScrollClipDisabledModifier"
        )
        self = .scrollClipDisabled(disabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .scrollClipDisabled(let disabled):
            _content.scrollClipDisabled(disabled)
        }
    }
}
