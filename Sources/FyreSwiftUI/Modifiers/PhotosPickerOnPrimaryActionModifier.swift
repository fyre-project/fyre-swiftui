#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Tells the page that the user has tapped the button that ends the choice in a `photosPicker`:
/// `photosPickerOnPrimaryAction(chosen)`. The `change` with the photos can come later, because they have to load first.
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
public struct PhotosPickerOnPrimaryActionModifier: Sendable {
    let action: String
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PhotosPickerOnPrimaryActionModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPickerOnPrimaryAction" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerOnPrimaryActionModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let action = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "action")
        }
        self.action = try FyreEventName(action, modifier: modifier).rawValue
    }

    public func body(content: Content) -> some View {
        PhotosPickerOnPrimaryActionModifierBody(action: action, content: content)
    }
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
private struct PhotosPickerOnPrimaryActionModifierBody<Content: View>: View {
    let action: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        content.photosPickerOnPrimaryAction { send(action, [:]) }
    }
}
#endif
