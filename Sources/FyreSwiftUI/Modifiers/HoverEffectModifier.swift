import SwiftUI

/// Modifier for applying hover effects on supported platforms.
///
/// Usage:
/// ```html
/// <button modifiers="hoverEffect()">...</button>
/// <button modifiers="hoverEffect(.highlight)">...</button>
/// <button modifiers="hoverEffect(.lift, isEnabled: true)">...</button>
/// <button modifiers="hoverEffect(.highlight, in: HoverEffectGroup(id: 'card', in: cards))">...</button>
/// ```
///
/// Only Apple Vision Pro has the form with a group, where `cards` is the id of a `<NamespaceContext>`.
#if os(iOS) || os(tvOS) || os(visionOS)
@available(iOS 13.4, tvOS 16.0, *)
enum HoverEffectModifier: @unchecked Sendable {
    case hoverEffect(HoverEffect, isEnabled: Bool)
    #if os(visionOS)
    case grouped(GroupedEffect, in: HoverEffectGroupReference?, isEnabled: Bool)

    /// The effects as the form with a group takes them.
    enum GroupedEffect: String, Sendable {
        case automatic, highlight, lift
    }
    #endif
}

@available(iOS 13.4, tvOS 16.0, *)
extension HoverEffectModifier: RuntimeViewModifier {
    static var baseName: String { "hoverEffect" }

    init(syntax: ModifierCall) throws {
        #if os(visionOS)
        let labels: Set = ["in", "isEnabled"]
        #else
        let labels: Set = ["isEnabled"]
        #endif
        try syntax.validateArguments(allowedLabels: labels, maxUnlabeled: 1, modifier: "HoverEffectModifier")
        #if os(visionOS)
        // SwiftUI's form with a group and no effect takes code.
        if syntax.argument(named: "in") != nil, syntax.unlabeledArgument(at: 0) == nil {
            throw ModifierParseError.closureNotSupported(
                modifier: "HoverEffectModifier", suggestion: "Name the 'effect', as in hoverEffect(.highlight, in: …)."
            )
        }
        #endif
        let effect: HoverEffect = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "effect", default: .automatic, modifier: "HoverEffectModifier")
        let isEnabled: Bool = try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: "HoverEffectModifier")
        #if os(visionOS)
        if let argument = syntax.argument(named: "in") {
            let name = syntax.unlabeledArgument(at: 0)?.expression.memberName(allowingBase: "HoverEffect")
            let grouped = name.flatMap(GroupedEffect.init(rawValue:)) ?? .automatic
            self = try .grouped(grouped, in: Self.group(argument.expression), isEnabled: isEnabled)
            return
        }
        #endif
        self = .hoverEffect(effect, isEnabled: isEnabled)
    }

    #if os(visionOS)
    private static func group(_ expression: ModifierExpr) throws -> HoverEffectGroupReference? {
        if expression.isNil { return nil }
        guard let group = try HoverEffectGroupReference(syntax: expression, modifier: "HoverEffectModifier") else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "HoverEffectModifier", argument: "in", reason: "expected HoverEffectGroup(…)"
            )
        }
        return group
    }
    #endif

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        #if os(visionOS)
        case .grouped(let effect, let group, let isEnabled):
            GroupedHoverEffectBody(effect: effect, group: group, isEnabled: isEnabled, content: _content)
        #endif
        case .hoverEffect(let effect, let isEnabled):
            // Keep a single view branch (preserving child `@State` across `isEnabled` toggles)
            // while invoking the concrete `View.hoverEffect(_: HoverEffect)` overload so Xcode 27
            // does not emit a missing `HoverEffect : CustomHoverEffect` witness table reference
            // (`_$s7SwiftUI11HoverEffectVAA06CustomcD0AAWP`) on iOS/tvOS Simulator runtimes.
            applyConcreteHoverEffect(_content.hoverEffect, effect)
                .hoverEffectDisabled(!isEnabled)
        }
    }
}

#if os(visionOS)
private struct GroupedHoverEffectBody<Content: View>: View {
    let effect: HoverEffectModifier.GroupedEffect
    let group: HoverEffectGroupReference?
    let isEnabled: Bool
    let content: Content

    @Environment(\.namespaces) private var namespaces

    var body: some View {
        let shown = group?.group(in: namespaces)
        switch effect {
        case .automatic: content.hoverEffect(.automatic, in: shown, isEnabled: isEnabled)
        case .highlight: content.hoverEffect(.highlight, in: shown, isEnabled: isEnabled)
        case .lift: content.hoverEffect(.lift, in: shown, isEnabled: isEnabled)
        }
    }
}
#endif

/// Disambiguates `View.hoverEffect(_ effect: HoverEffect)` from the newer
/// 2-parameter `hoverEffect(_: some CustomHoverEffect, isEnabled:)` overload.
/// That one needs `HoverEffect : CustomHoverEffect`, which SwiftUI only has since version 27.
/// So an app that is built with Xcode 27 would not even start on iOS 26.
@MainActor
private func applyConcreteHoverEffect<R: View>(_ apply: (HoverEffect) -> R, _ effect: HoverEffect) -> R {
    apply(effect)
}
#endif
