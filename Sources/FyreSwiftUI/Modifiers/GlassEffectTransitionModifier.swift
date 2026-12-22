import SwiftUI

/// Chooses how a glass effect comes and goes: `.matchedGeometry`, `.materialize` or `.identity`.
///
/// ```xml
/// <Text style='glassEffect().glassEffectID("play", in: glass).glassEffectTransition(.materialize)'>Play</Text>
/// ```
public enum GlassEffectTransitionModifier: @unchecked Sendable {
    /// A `SwiftUI.GlassEffectTransition`, which older systems do not have.
    case glassEffectTransition(Any)
}

extension GlassEffectTransitionModifier: RuntimeViewModifier {
    public static var baseName: String { "glassEffectTransition" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "GlassEffectTransitionModifier")
        var reason = "glass transitions need iOS, macOS, tvOS or watchOS 26"
        #if !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            if let argument = syntax.unlabeledArgument(at: 0),
               let transition = SwiftUI.GlassEffectTransition(syntax: argument.expression) {
                self = .glassEffectTransition(transition)
                return
            }
            reason = "expected .matchedGeometry, .materialize or .identity"
        }
        #endif
        throw ModifierParseError.invalidArgumentValue(
            modifier: "GlassEffectTransitionModifier",
            argument: "transition",
            reason: reason
        )
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        #if os(visionOS)
        _content
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *),
           case .glassEffectTransition(let value) = self,
           let transition = value as? SwiftUI.GlassEffectTransition {
            _content.glassEffectTransition(transition)
        } else {
            _content
        }
        #endif
    }
}
