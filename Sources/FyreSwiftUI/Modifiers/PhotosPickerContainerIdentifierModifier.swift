#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Shows only one album in a `photosPicker`: `photosPickerContainerIdentifier(attr(album))`. Only the app can find out which
/// identifier an album has, so it has to give it to the page.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
public struct PhotosPickerContainerIdentifierModifier: Sendable {
    let text: String?
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerContainerIdentifierModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerContainerIdentifier" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerContainerIdentifierModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "containerIdentifier")
        }
        text = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "containerIdentifier", modifier: modifier)
    }

    public func body(content: Content) -> some View {
        content.photosPickerContainerIdentifier(text)
    }
}
#endif
