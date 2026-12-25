import SwiftUI

/// Modifier for disabling hover effects.
///
/// Usage:
/// ```html
/// <button modifiers="hoverEffectDisabled()">No hover</button>
/// <button modifiers="hoverEffectDisabled(true)">No hover</button>
/// <button modifiers="hoverEffectDisabled(false)">Has hover</button>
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
