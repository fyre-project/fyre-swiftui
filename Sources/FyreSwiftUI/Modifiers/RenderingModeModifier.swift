import SwiftUI

@MainActor
enum RenderingModeModifier: RuntimeImageModifier {
    case renderingMode(Image.TemplateRenderingMode?)

    static let baseName = "renderingMode"

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "RenderingModeModifier")
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "RenderingModeModifier", argument: "renderingMode")
        }
        self = .renderingMode(try syntax.parseOptionalUnlabeledArgument(
            at: 0,
            name: argument.label ?? "renderingMode",
            modifier: "RenderingModeModifier"
        ))
    }

    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image {
        switch self {
        case .renderingMode(let mode):
            content.renderingMode(mode)
        }
    }
}

extension Image.TemplateRenderingMode: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "Image.TemplateRenderingMode") {
        case "template": self = .template
        case "original": self = .original
        default: return nil
        }
    }
}
