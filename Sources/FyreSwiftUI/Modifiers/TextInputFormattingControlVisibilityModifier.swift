import SwiftUI

/// Whether the system shows controls that format text in one of its places:
/// `style="textInputFormattingControlVisibility(.hidden, for: .contextMenu)"`. The places are `.all`,
/// `.default`, `.contextMenu`, `.accessoryBar` and `.fontPanel` on macOS and `.inputAssistant` on iOS,
/// one or a list of them.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
public enum TextInputFormattingControlVisibilityModifier: Sendable {
    case textInputFormattingControlVisibility(Visibility, placement: TextInputFormattingControlPlacement.Set)
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
extension TextInputFormattingControlVisibilityModifier: RuntimeViewModifier {
    public static var baseName: String { "textInputFormattingControlVisibility" }

    public init(syntax: ModifierCall) throws {
        let modifier = "TextInputFormattingControlVisibilityModifier"
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: modifier)
        let visibility: Visibility = try syntax.parseUnlabeledArgument(at: 0, name: "visibility", modifier: modifier)
        guard let placement: TextInputFormattingControlPlacement.Set = try syntax.parseOptionalArgument(
            named: "for", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "for")
        }
        self = .textInputFormattingControlVisibility(visibility, placement: placement)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .textInputFormattingControlVisibility(let visibility, let placement):
            content.textInputFormattingControlVisibility(visibility, for: placement)
        }
    }
}
