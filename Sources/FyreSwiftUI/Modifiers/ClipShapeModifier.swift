import SwiftUI

/// Cuts an element to a shape. The corners of `.rect(corners: .concentric)` follow those of what is around it.
///
/// ```vml
/// <Image name="harbour" style="clipShape(.rect(cornerRadius: 12))" />
/// ```
enum ClipShapeModifier: @unchecked Sendable {
    case clipShape(AnyShape, style: SwiftUICore.FillStyle)
}

extension ClipShapeModifier: RuntimeViewModifier {
    static var baseName: String { "clipShape" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["style"], maxUnlabeled: 1, modifier: "ClipShapeModifier")
        guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ AnyShape(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ClipShapeModifier", argument: "shape")
        }
        let style: SwiftUICore.FillStyle = try syntax.parseDefaultArgument(named: "style", default: FillStyle(), modifier: "ClipShapeModifier")
        self = .clipShape(value0, style: style)
    }
    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .clipShape(let value0, style: let style):
            _content.clipShape(value0, style: style)
        }
    }
}
