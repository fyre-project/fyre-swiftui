#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Says above the title of a `photosPicker` what to do, until the user has chosen a photo:
/// `photosPickerPrompt("Choose a photo of your bike")`.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
public struct PhotosPickerPromptModifier: Sendable {
    let text: String?
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerPromptModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerPrompt" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerPromptModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "prompt")
        }
        text = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "prompt", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerPrompt(text)
    }
}
#endif
