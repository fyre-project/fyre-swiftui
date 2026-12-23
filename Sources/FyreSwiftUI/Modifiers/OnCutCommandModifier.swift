#if os(macOS)
import SwiftUI

/// Puts something of the page on the clipboard when the user chooses Cut in the Edit menu, and tells the page. The page
/// has to remove what was cut.
///
/// A page writes `onCutCommand("item-1", perform: rowCut)`, or a list such as `["item-1", URL(string: "https://fyre.dev")]`.
/// With `nil`, the menu item stays grey. The element or something inside of it needs the keyboard focus.
public enum OnCutCommandModifier: Sendable {
    case onCutCommand(payloads: [FyreTransferPayload], perform: String)
}

extension OnCutCommandModifier: RuntimeViewModifier {
    public static var baseName: String { "onCutCommand" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnCutCommandModifier"
        try syntax.validateArguments(allowedLabels: ["perform"], maxUnlabeled: 1, modifier: modifier)
        self = .onCutCommand(
            payloads: try syntax.payloads(modifier: modifier),
            perform: try syntax.argument(named: "perform").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "itemCut"
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onCutCommand(let payloads, let perform):
            OnCutCommandBody(payloads: payloads, event: perform, content: content)
        }
    }
}

private struct OnCutCommandBody<Content: View>: View {
    let payloads: [FyreTransferPayload]
    let event: String
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        content.onCutCommand(perform: target.element?.offer(payloads, as: event))
    }
}
#endif
