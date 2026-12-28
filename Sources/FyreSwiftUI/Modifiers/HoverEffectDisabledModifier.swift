import SwiftUI

/// Takes the hover effects away from what is inside. The outer one counts: inside of it, `hoverEffectDisabled(false)` changes nothing.
///
/// ```vml
/// <HStack style="hoverEffectDisabled()">
///     <Button style="hoverEffect(.lift)">Play</Button>
/// </HStack>
/// ```
#if os(iOS) || os(tvOS) || os(visionOS)
enum HoverEffectDisabledModifier: @unchecked Sendable {
    case hoverEffectDisabled(Bool)
}

extension HoverEffectDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "hoverEffectDisabled" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "HoverEffectDisabledModifier")
        let disabled: Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "disabled", default: true, modifier: "HoverEffectDisabledModifier")
        self = .hoverEffectDisabled(disabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .hoverEffectDisabled(let disabled):
            _content.hoverEffectDisabled(disabled)
        }
    }
}
#endif
