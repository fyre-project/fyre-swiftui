import SwiftUI

/// Draws an element and all that is inside into one picture first. That is faster for many shapes on top of each other.
///
/// ```vml
/// <ZStack style="drawingGroup()">
///     <Circle style="fill(.red).opacity(0.5)" />
///     <Rectangle style="fill(.blue).opacity(0.5)" />
/// </ZStack>
/// ```
///
/// It can only have texts, images and shapes in it, and no controls or videos. `drawingGroup(opaque: true, colorMode: .linear)` is for a picture
/// without transparent parts, and mixes the colors in another way. `colorMode` is `.nonLinear`, `.linear` or `.extendedLinear`.
enum DrawingGroupModifier: @unchecked Sendable {
    case drawingGroup(opaque: Bool, colorMode: ColorRenderingMode)
}

extension DrawingGroupModifier: RuntimeViewModifier {
    static var baseName: String { "drawingGroup" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["opaque", "colorMode"], maxUnlabeled: 0, modifier: "DrawingGroupModifier")
        let opaque: Bool = try syntax.parseDefaultArgument(named: "opaque", default: false, modifier: "DrawingGroupModifier")
        let colorMode: ColorRenderingMode = try syntax.parseDefaultArgument(named: "colorMode", default: .nonLinear, modifier: "DrawingGroupModifier")
        self = .drawingGroup(opaque: opaque, colorMode: colorMode)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .drawingGroup(let opaque, let colorMode):
            _content.drawingGroup(opaque: opaque, colorMode: colorMode)
        }
    }
}
