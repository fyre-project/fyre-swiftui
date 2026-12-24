#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Takes parts of a `photosPicker` away: `photosPickerDisabledCapabilities([.search, .collectionNavigation])`.
public struct PhotosPickerDisabledCapabilitiesModifier: Sendable {
    let capabilities: PHPickerCapabilities
}

extension PhotosPickerDisabledCapabilitiesModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerDisabledCapabilities" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerDisabledCapabilitiesModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        capabilities = try syntax.parseUnlabeledArgument(at: 0, name: "disabledCapabilities", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerDisabledCapabilities(capabilities)
    }
}
#endif
