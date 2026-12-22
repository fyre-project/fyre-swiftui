import SwiftUI

/// The distance between lines of text: `style="lineHeight(.loose)"`, or `.tight`, `.normal`, `.variable`,
/// `.multiple(factor: 1.5)`, `.leading(increase: 4)`, `.exact(points: 20)` or `nil`.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
public enum LineHeightModifier: Sendable {
    case lineHeight(AttributedString.LineHeight?)
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
extension LineHeightModifier: RuntimeViewModifier {
    public static var baseName: String { "lineHeight" }

    public init(syntax: ModifierCall) throws {
        let modifier = "LineHeightModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "lineHeight")
        }
        self = .lineHeight(try syntax.parseOptionalUnlabeledArgument(at: 0, name: "lineHeight", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .lineHeight(let lineHeight):
            content.lineHeight(lineHeight)
        }
    }
}
