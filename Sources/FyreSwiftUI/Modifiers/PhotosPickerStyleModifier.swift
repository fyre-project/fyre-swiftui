#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Says how a `photosPicker` looks: `photosPickerStyle(.compact)` shows one row of photos, and those are large.
///
/// With `.inline` or `.compact`, a `<PhotosPicker>` shows the photos inside of the page. `.inline` changes nothing for
/// the modifier `photosPicker`.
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
        content.photosPickerStyle(style).environment(\.fyrePhotosPickerStyle, style)
    }
}

extension EnvironmentValues {
    /// The `photosPickerStyle` around a `<PhotosPicker>`, which SwiftUI does not tell.
    @Entry var fyrePhotosPickerStyle: PhotosPickerStyle?
}
#endif
