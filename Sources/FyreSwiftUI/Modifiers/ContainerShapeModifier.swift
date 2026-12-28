import SwiftUI

/// Says which shape an element has, so that a `<ContainerRelativeShape>` inside can follow it.
///
/// ```vml
/// <ZStack style="frame(width: 200, height: 120).containerShape(.rect(cornerRadius: 24))">
///     <ContainerRelativeShape style="fill(.blue)" />
///     <ContainerRelativeShape style="fill(.white).padding(8)" />
/// </ZStack>
/// ```
enum ContainerShapeModifier: @unchecked Sendable {
    case containerShape(AnyInsettableShape)
}

extension ContainerShapeModifier: RuntimeViewModifier {
    static var baseName: String { "containerShape" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ContainerShapeModifier")
        guard let shape = syntax.unlabeledArgument(at: 0).flatMap({ AnyInsettableShape(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContainerShapeModifier", argument: "shape")
        }
        self = .containerShape(shape)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .containerShape(let shape):
            // SwiftUI has a `containerShape` of its own for rounded rectangles. Without it, a `<ConcentricRectangle>`
            // inside draws all its corners as concentric ones.
            if let rounded = shape.base as? any RoundedRectangularShape {
                container(_content, rounded)
            } else {
                _content.containerShape(shape)
            }
        }
    }

    private func container(_ content: Content, _ shape: some RoundedRectangularShape) -> AnyView {
        AnyView(content.containerShape(shape))
    }
}
