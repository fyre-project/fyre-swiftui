import SwiftUI

/// The distance between lines of text: `style="lineHeight(.loose)"`, or `.tight`, `.normal`, `.variable`,
/// `.multiple(factor: 1.5)`, `.leading(increase: 4)`, `.exact(points: 20)` or `nil`.
enum LineHeightModifier: Sendable {
    case lineHeight(AttributedString.LineHeight?)
}

extension LineHeightModifier: RuntimeViewModifier {
    static var baseName: String { "lineHeight" }

    init(syntax: ModifierCall) throws {
        let modifier = "LineHeightModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "lineHeight")
        }
        self = .lineHeight(try syntax.parseOptionalUnlabeledArgument(at: 0, name: "lineHeight", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .lineHeight(let lineHeight):
            content.lineHeight(lineHeight)
        }
    }
}
