import SwiftUI

/// Modifier for adding help text to views.
///
/// Usage:
/// ```html
/// <button modifiers='help("Click to submit")'>
/// ```
public enum HelpModifier: @unchecked Sendable {
    case help(String)
}

extension HelpModifier: RuntimeViewModifier {
    public static var baseName: String { "help" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "HelpModifier")
        guard let text = syntax.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "HelpModifier", argument: "text")
        }
        self = .help(text)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .help(let text):
            _content.help(text)
        }
    }
}

/// From OS 27 a tab and a section of tabs have a help text of their own, not only what they show.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension HelpModifier: FyreElementModifier {
    static var tagNames: [String] { ["Tab", "TabSection"] }
}
