import SwiftUI

#if os(visionOS)

/// A slot of the page over the view, in three dimensions: `spatialOverlay(content: :label)`, with
/// `alignment: .front` or another place.
@available(visionOS 26.0, *)
enum SpatialOverlayModifier: Sendable {
    case spatialOverlay(alignment: Alignment3D, content: ViewReference)
}

@available(visionOS 26.0, *)
extension SpatialOverlayModifier: RuntimeViewModifier {
    static var baseName: String { "spatialOverlay" }

    init(syntax: ModifierCall) throws {
        let modifier = "SpatialOverlayModifier"
        try syntax.validateArguments(allowedLabels: ["alignment", "content"], maxUnlabeled: 0, modifier: modifier)
        let alignment: Alignment3D = try syntax.parseDefaultArgument(
            named: "alignment", default: .center, modifier: modifier
        )
        self = .spatialOverlay(alignment: alignment, content: try syntax.slot("content", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .spatialOverlay(let alignment, let slot):
            content.modifier(FyreSlotModifier(slot: slot) { content, shown in
                AnyView(content.spatialOverlay(alignment: alignment) { shown })
            })
        }
    }
}
#endif
