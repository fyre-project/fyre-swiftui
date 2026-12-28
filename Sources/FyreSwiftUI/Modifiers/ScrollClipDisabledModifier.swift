import SwiftUI
/// Lets the content of a scroll view show outside of it, so that a shadow is not cut off. `scrollClipDisabled(false)` cuts it off, as usual.
///
/// ```vml
/// <ScrollView axes="horizontal" style="scrollClipDisabled()">
///     <Text style="padding().background(.white, in: .capsule).shadow(radius: 8)">Today</Text>
/// </ScrollView>
/// ```
enum ScrollClipDisabledModifier: @unchecked Sendable {
    case scrollClipDisabled(Bool)
}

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
