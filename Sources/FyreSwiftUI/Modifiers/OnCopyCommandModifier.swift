#if os(macOS)
import SwiftUI

/// Puts something of the page on the clipboard when the user chooses Copy in the Edit menu, and tells the page.
///
/// A page writes `onCopyCommand("item-1", perform: rowCopied)`, or a list such as `["item-1", URL(string: "https://fyre.dev")]`.
/// With `nil`, the menu item stays grey. The element or something inside of it needs the keyboard focus.
public enum OnCopyCommandModifier: Sendable {
    case onCopyCommand(payloads: [FyreTransferPayload], perform: String)
}

extension OnCopyCommandModifier: RuntimeViewModifier {
    public static var baseName: String { "onCopyCommand" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnCopyCommandModifier"
        try syntax.validateArguments(allowedLabels: ["perform"], maxUnlabeled: 1, modifier: modifier)
        self = .onCopyCommand(
            payloads: try syntax.payloads(modifier: modifier),
            perform: try syntax.argument(named: "perform").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "itemCopy"
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onCopyCommand(let payloads, let perform):
            OnCopyCommandBody(payloads: payloads, event: perform, content: content)
        }
    }
}

private struct OnCopyCommandBody<Content: View>: View {
    let payloads: [FyreTransferPayload]
    let event: String
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        content.onCopyCommand(perform: target.element?.offer(payloads, as: event))
    }
}
#endif
