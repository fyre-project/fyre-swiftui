import SwiftUI
import UniformTypeIdentifiers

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
        content.pasteDestination(for: PastedItem.self) { items in
            let missing = items.first.map { max(0, $0.count - items.count) } ?? 1
            element?.receive(items.map(\.item) + [FyreTransferItem?](repeating: nil, count: missing), as: actionEvent)
        }
    }
}

/// A thing from the clipboard. SwiftUI leaves out those that do not come, so each one also says how many there were.
private struct PastedItem: Transferable {
    let item: FyreTransferItem
    let count: Int

    /// SwiftUI asks for this before it reads a thing, so nobody has copied something else yet.
    static var transferRepresentation: some TransferRepresentation {
        let types = UIPasteboard.general.types(forItemSet: nil) ?? []
        let count = types.count { types in types.contains { UTType($0)?.conforms(to: .data) == true } }
        ProxyRepresentation { (item: FyreTransferItem) in Self(item: item, count: count) }
    }
}
#endif
#endif
