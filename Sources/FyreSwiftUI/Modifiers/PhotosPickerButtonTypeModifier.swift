#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Says which buttons a `photosPicker` has: `photosPickerButtonType(primary: .done, secondary: .back)`.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
public struct PhotosPickerButtonTypeModifier: Sendable {
    let primary: PHPickerPrimaryButtonType
    let secondary: PHPickerSecondaryButtonType
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerButtonTypeModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerButtonType" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerButtonTypeModifier"
        try syntax.validateArguments(allowedLabels: ["primary", "secondary"], maxUnlabeled: 0, modifier: modifier)
        guard let primary = syntax.argument(named: "primary").flatMap({ PHPickerPrimaryButtonType(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "primary")
        }
        guard let secondary = syntax.argument(named: "secondary").flatMap({ PHPickerSecondaryButtonType(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "secondary")
        }
        self.primary = primary
        self.secondary = secondary
    }

    public func body(content: Content) -> some View {
        content.photosPickerButtonType(primary: primary, secondary: secondary)
    }
}
#endif
