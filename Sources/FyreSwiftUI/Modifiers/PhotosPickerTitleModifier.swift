#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Gives a `photosPicker` a title: `photosPickerTitle("Profile Photo")`.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
struct PhotosPickerTitleModifier: Sendable {
    let text: String?
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerTitleModifier: RuntimeViewModifier {
    static var baseName: String { "photosPickerTitle" }

    init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerTitleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "title")
        }
        text = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "title", modifier: modifier)
    }

    func body(content: Content) -> some View {
        content.photosPickerTitle(text)
    }
}
#endif
