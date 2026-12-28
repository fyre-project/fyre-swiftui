import SwiftUI

/// Takes away what the system draws around or behind an element with the focus. The outer one counts: inside of it, `focusEffectDisabled(false)`
/// changes nothing.
///
/// ```vml
/// <Button style="focusEffectDisabled()">Play</Button>
/// ```
enum FocusEffectDisabledModifier: @unchecked Sendable {
    case focusEffectDisabled(Bool)
}

extension FocusEffectDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "focusEffectDisabled" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "FocusEffectDisabledModifier")
        let disabled: Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "disabled", default: true, modifier: "FocusEffectDisabledModifier")
        self = .focusEffectDisabled(disabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .focusEffectDisabled(let disabled):
            _content.focusEffectDisabled(disabled)
        }
    }
}
