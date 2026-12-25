import SwiftUI

/// Modifier for rasterizing a view hierarchy.
///
/// Usage:
/// ```html
/// <vstack modifiers="drawingGroup()">
/// <vstack modifiers="drawingGroup(opaque: true)">
/// <vstack modifiers="drawingGroup(opaque: true, colorMode: .linear)">
/// ```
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
