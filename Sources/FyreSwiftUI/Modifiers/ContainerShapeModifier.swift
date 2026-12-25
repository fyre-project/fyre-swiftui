import SwiftUI

/// Modifier for setting the container shape.
///
/// Usage:
/// ```html
/// <vstack modifiers="containerShape(.rect(cornerRadius: 10))">...</vstack>
/// <vstack modifiers="containerShape(.capsule)">...</vstack>
/// ```
public enum ContainerShapeModifier: @unchecked Sendable {
    case containerShape(AnyInsettableShape)
}

extension ContainerShapeModifier: RuntimeViewModifier {
    public static var baseName: String { "containerShape" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ContainerShapeModifier")
        guard let shape = syntax.unlabeledArgument(at: 0).flatMap({ AnyInsettableShape(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContainerShapeModifier", argument: "shape")
        }
        self = .containerShape(shape)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .containerShape(let shape):
            // SwiftUI has a `containerShape` of its own for rounded rectangles. Without it, a `<ConcentricRectangle>`
            // inside draws all its corners as concentric ones.
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *),
               let rounded = shape.base as? any RoundedRectangularShape {
                container(_content, rounded)
            } else {
                _content.containerShape(shape)
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private func container(_ content: Content, _ shape: some RoundedRectangularShape) -> AnyView {
        AnyView(content.containerShape(shape))
    }
}
