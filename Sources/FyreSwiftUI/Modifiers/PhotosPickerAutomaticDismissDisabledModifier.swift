#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Keeps a `photosPicker` open when the user taps one of its buttons: `photosPickerAutomaticDismissDisabled()`. The page closes
/// it with its attribute, for example when it hears the event of a `photosPickerOnPrimaryAction`.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
struct PhotosPickerAutomaticDismissDisabledModifier: Sendable {
    let isDisabled: Bool
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerAutomaticDismissDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "photosPickerAutomaticDismissDisabled" }

    init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerAutomaticDismissDisabledModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        isDisabled = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "isDisabled", default: true, modifier: modifier)
    }

    func body(content: Content) -> some View {
        content.photosPickerAutomaticDismissDisabled(isDisabled)
    }
}
#endif
