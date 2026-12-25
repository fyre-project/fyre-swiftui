#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Says how a `photosPicker` looks: `photosPickerStyle(.compact)` shows one row of photos, and those are large.
///
/// `.inline` changes nothing here. It is for SwiftUI's view `PhotosPicker`, which shows the photos inside of a page.
public struct PhotosPickerStyleModifier: Sendable {
    let style: PhotosPickerStyle
}

extension PhotosPickerStyleModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerStyle" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerStyleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        style = try syntax.parseUnlabeledArgument(at: 0, name: "style", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerStyle(style)
    }
}
#endif
