import SwiftUI

/// Takes away the effect that a row in a list has when people look at it. `listRowHoverEffectDisabled(false)` leaves it. Only Apple Vision Pro has
/// this.
///
/// ```vml
/// <List>
///     <Text style="listRowHoverEffectDisabled()">Nothing to choose here</Text>
/// </List>
/// ```
enum ListRowHoverEffectDisabledModifier: @unchecked Sendable {
    #if os(visionOS)
    case listRowHoverEffectDisabled(Swift.Bool)
    #endif
}

extension ListRowHoverEffectDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "listRowHoverEffectDisabled" }

    init(syntax: ModifierCall) throws {
        #if os(visionOS)
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ListRowHoverEffectDisabledModifier")
        let value0: Swift.Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "disabled", default: true, modifier: "ListRowHoverEffectDisabledModifier")
        self = .listRowHoverEffectDisabled(value0)
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "ListRowHoverEffectDisabledModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(visionOS)
        switch self {
        case .listRowHoverEffectDisabled(let value0):
            _content.listRowHoverEffectDisabled(value0)
        }
        #else
        _content
        #endif
    }
}
