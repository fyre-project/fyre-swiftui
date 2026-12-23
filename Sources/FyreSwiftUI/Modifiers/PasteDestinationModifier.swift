import SwiftUI

/// Gives the page the files and texts that people paste into an element.
#if os(iOS) || os(macOS)
@available(iOS 27.0, macOS 13.0, *)
public enum PasteDestinationModifier: @unchecked Sendable {
    case pasteDestination(action: String)
}

@available(iOS 27.0, macOS 13.0, *)
extension PasteDestinationModifier: RuntimeViewModifier {
    public static var baseName: String { "pasteDestination" }

    public init(syntax: ModifierCall) throws {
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
    public func body(content _content: Content) -> some View {
        switch self {
        case .pasteDestination(let action):
            PasteDestinationModifierBody(
                actionEvent: action,
                content: _content
            )
        }
    }
}

@available(iOS 27.0, macOS 13.0, *)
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
