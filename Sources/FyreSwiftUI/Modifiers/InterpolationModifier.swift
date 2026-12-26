import SwiftUI

@MainActor
enum InterpolationModifier: RuntimeImageModifier {
    case interpolation(Image.Interpolation)

    static let baseName = "interpolation"

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "InterpolationModifier")
        guard let value = syntax.unlabeledArgument(at: 0).flatMap({ Image.Interpolation(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "InterpolationModifier", argument: "interpolation")
        }
        self = .interpolation(value)
    }

    /// Without interpolation, each pixel on the screen is one of the file.
    var pixels: ImagePixels {
        switch self {
        case .interpolation(.none): .all
        default: .unchanged
        }
    }

    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image {
        switch self {
        case .interpolation(let value):
            content.interpolation(value)
        }
    }
}

extension Image.Interpolation: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "Image.Interpolation") {
        case "none": self = .none
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        default: return nil
        }
    }
}
