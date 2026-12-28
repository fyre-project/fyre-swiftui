import SwiftUI

#if os(iOS) || os(tvOS) || os(visionOS)
/// Chooses the effect that `hoverEffect()` has inside: `.automatic`, `.highlight` or `.lift`.
///
/// ```vml
/// <HStack style="defaultHoverEffect(.lift)">
///     <Button style="hoverEffect()">Play</Button>
///     <Button style="hoverEffect()">Pause</Button>
/// </HStack>
/// ```
enum DefaultHoverEffectModifier: @unchecked Sendable {
    case defaultHoverEffect(SwiftUI.HoverEffect?)
}

extension DefaultHoverEffectModifier: RuntimeViewModifier {
    static var baseName: String { "defaultHoverEffect" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "DefaultHoverEffectModifier")
        let value0: SwiftUI.HoverEffect? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "effect", modifier: "DefaultHoverEffectModifier")
        self = .defaultHoverEffect(value0)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .defaultHoverEffect(let value0):
            _content.defaultHoverEffect(value0)
        }
    }
}
#endif
