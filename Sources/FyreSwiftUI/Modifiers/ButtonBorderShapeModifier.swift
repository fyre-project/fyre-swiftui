import SwiftUI

/// Modifier for setting the button border shape.
///
/// Usage:
/// ```html
/// <button modifiers="buttonBorderShape(.capsule)">Capsule</button>
/// <button modifiers="buttonBorderShape(.roundedRectangle)">Rounded</button>
/// <button modifiers="buttonBorderShape(.automatic)">Auto</button>
/// ```
enum ButtonBorderShapeModifier: @unchecked Sendable {
    case buttonBorderShape(ButtonBorderShape)
}

extension ButtonBorderShapeModifier: RuntimeViewModifier {
    static var baseName: String { "buttonBorderShape" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ButtonBorderShapeModifier")
        guard let shape = syntax.unlabeledArgument(at: 0).flatMap({ ButtonBorderShape(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ButtonBorderShapeModifier", argument: "shape")
        }
        self = .buttonBorderShape(shape)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .buttonBorderShape(let shape):
            _content.buttonBorderShape(shape)
        }
    }
}
