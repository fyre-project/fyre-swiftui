import SwiftUI

/// Modifier for setting the background style.
///
/// Usage:
/// ```html
/// <vstack modifiers="backgroundStyle(.blue)">...</vstack>
/// <vstack modifiers="backgroundStyle(.ultraThinMaterial)">...</vstack>
/// <vstack modifiers="backgroundStyle(.linearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))">...</vstack>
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
