#if os(iOS) || os(macOS) || os(visionOS)
import PhotosUI
import SwiftUI

/// Lets a `photosPicker` begin with a search: `photosPickerSearchText("Flowers")`.
@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
public struct PhotosPickerSearchTextModifier: Sendable {
    let text: String?
}

@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
extension PhotosPickerSearchTextModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerSearchText" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerSearchTextModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "searchText")
        }
        text = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "searchText", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerSearchText(text)
    }
}
#endif
