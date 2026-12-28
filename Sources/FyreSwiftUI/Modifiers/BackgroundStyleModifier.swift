import SwiftUI

/// Says what `.background` means in an element and in all that is inside: a color, a gradient or a material.
///
/// ```vml
/// <VStack style="backgroundStyle(.yellow)">
///     <Text style="padding().background(.background, in: .rect(cornerRadius: 8))">Answer Ada</Text>
/// </VStack>
/// ```
enum BackgroundStyleModifier: @unchecked Sendable {
    case backgroundStyle(AnyShapeStyle)
}

extension BackgroundStyleModifier: RuntimeViewModifier {
    static var baseName: String { "backgroundStyle" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "BackgroundStyleModifier")
        guard let style = syntax.unlabeledArgument(at: 0).flatMap({ AnyShapeStyle(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "BackgroundStyleModifier", argument: "style")
        }
        self = .backgroundStyle(style)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .backgroundStyle(let style):
            _content.backgroundStyle(style)
        }
    }
}
