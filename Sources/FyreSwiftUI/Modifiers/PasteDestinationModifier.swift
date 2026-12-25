import SwiftUI

/// Gives the page the files and texts that people paste into an element.
#if os(iOS) || os(macOS)
@available(iOS 27.0, macOS 13.0, *)
enum PasteDestinationModifier: @unchecked Sendable {
    case pasteDestination(action: String)
}

@available(iOS 27.0, macOS 13.0, *)
extension PasteDestinationModifier: RuntimeViewModifier {
    static var baseName: String { "pasteDestination" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["action"],
            maxUnlabeled: 0,
            modifier: "PasteDestinationModifier"
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "PasteDestinationModifier").rawValue
        } ?? "itemPaste"
        self = .pasteDestination(action: action)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .pasteDestination(let action):
            #if os(macOS)
            // It is the same command, but SwiftUI does not say here if something has not come.
            OnPasteCommandBody(types: nil, event: action, content: _content)
            #else
            PasteDestinationModifierBody(actionEvent: action, content: _content)
            #endif
        }
    }
}

#if os(iOS)
@available(iOS 27.0, *)
private struct PasteDestinationModifierBody<Content: View>: View {
    let actionEvent: String
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element
        content.pasteDestination(for: FyreTransferItem.self) { items in
            element?.receive(items, as: actionEvent)
        }
    }
}
#endif
#endif
