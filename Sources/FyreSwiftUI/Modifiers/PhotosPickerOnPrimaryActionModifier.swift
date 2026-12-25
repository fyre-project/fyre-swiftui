#if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
import PhotosUI
import SwiftUI

/// Tells the page that the user has tapped the button that ends the choice in a `photosPicker`:
/// `photosPickerOnPrimaryAction(chosen)`. The photos have to load first, so the page hears of the tap after the `change` with them.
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

    private let target = FyreTransferTarget()
    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        let files = target.element?.files
        content.photosPickerOnPrimaryAction {
            // SwiftUI has already said which photos these are.
            let loading = files?.choice
            Task {
                await loading?.value
                // The user can still tap "Cancel" while they load.
                if loading?.isCancelled != true { send(action, [:]) }
            }
        }
    }
}
#endif
