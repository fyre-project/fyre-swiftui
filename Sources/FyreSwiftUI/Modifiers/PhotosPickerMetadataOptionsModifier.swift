#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Says what a `photosPicker` leaves out of the photos: `photosPickerMetadataOptions(.removeLocation)`. The user can put it
/// back in the picker.
@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
public struct PhotosPickerMetadataOptionsModifier: Sendable {
    let options: PHPickerMetadataOptions
}

@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
extension PhotosPickerMetadataOptionsModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerMetadataOptions" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerMetadataOptionsModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        options = try syntax.parseUnlabeledArgument(at: 0, name: "metadataOptions", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerMetadataOptions(options)
    }
}
#endif
