import SwiftUI

/// The shape of the border of a text field: `style="textInputBorderShape(.capsule)"`,
/// or `.roundedRectangle` or `.automatic`.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum TextInputBorderShapeModifier: @unchecked Sendable {
    case textInputBorderShape(TextInputBorderShape)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension TextInputBorderShapeModifier: RuntimeViewModifier {
    public static var baseName: String { "textInputBorderShape" }

    public init(syntax: ModifierCall) throws {
        let modifier = "TextInputBorderShapeModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .textInputBorderShape(try syntax.parseUnlabeledArgument(at: 0, name: "shape", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .textInputBorderShape(let value):
            content.textInputBorderShape(value)
        }
    }
}
