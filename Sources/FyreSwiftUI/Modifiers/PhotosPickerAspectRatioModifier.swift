#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Says how wide the photos in the grid of a `photosPicker` are: `photosPickerAspectRatio(PHPickerAspectRatio(1.5))`, or
/// `.device` for the shape of the screen.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
public struct PhotosPickerAspectRatioModifier: Sendable {
    let aspectRatio: PHPickerAspectRatio?
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerAspectRatioModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerAspectRatio" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerAspectRatioModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "aspectRatio")
        }
        aspectRatio = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "aspectRatio", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerAspectRatio(aspectRatio)
    }
}
#endif
