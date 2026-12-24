#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Hides the bars of a `photosPicker`: `photosPickerAccessoryVisibility(.hidden, edges: .bottom)`.
///
/// The bar at the top has the buttons that close the picker. Without it, the user can only swipe the picker away.
public struct PhotosPickerAccessoryVisibilityModifier: Sendable {
    let visibility: Visibility
    let edges: Edge.Set
}

extension PhotosPickerAccessoryVisibilityModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerAccessoryVisibility" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerAccessoryVisibilityModifier"
        try syntax.validateArguments(allowedLabels: ["edges"], maxUnlabeled: 1, modifier: modifier)
        visibility = try syntax.parseUnlabeledArgument(at: 0, name: "visibility", modifier: modifier)
        edges = try syntax.parseDefaultArgument(named: "edges", default: .all, modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerAccessoryVisibility(visibility, edges: edges)
    }
}
#endif
