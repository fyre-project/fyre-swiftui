import SwiftUI

@MainActor
enum AntialiasedModifier: RuntimeImageModifier {
    case antialiased(Bool)

    static let baseName = "antialiased"

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AntialiasedModifier")
        guard let value = syntax.unlabeledArgument(at: 0).flatMap({ Bool(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "AntialiasedModifier", argument: "isAntialiased")
        }
        self = .antialiased(value)
    }

    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image {
        switch self {
        case .antialiased(let isAntialiased):
            content.antialiased(isAntialiased)
        }
    }
}
