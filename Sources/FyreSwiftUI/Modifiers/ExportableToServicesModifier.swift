#if os(macOS)
import SwiftUI

/// Offers a text, an address or a picture of the page to the Services menu.
///
/// A page writes `exportableToServices("item-1", onEdit: edited)`. The `edited` event has what a service has made of it.
enum ExportableToServicesModifier: Sendable {
    case exportableToServices([FyreTransferPayload], onEdit: String?)
}

extension ExportableToServicesModifier: RuntimeViewModifier {
    static var baseName: String { "exportableToServices" }

    init(syntax: ModifierCall) throws {
        let modifier = "ExportableToServicesModifier"
        try syntax.validateArguments(allowedLabels: ["onEdit"], maxUnlabeled: 1, modifier: modifier)
        self = .exportableToServices(
            try syntax.payloads(modifier: modifier),
            onEdit: try syntax.argument(named: "onEdit").map { try FyreEventName($0, modifier: modifier).rawValue }
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .exportableToServices(let payloads, let onEdit):
            FyreExportSource(types: nil, payloads: payloads, editEvent: onEdit, content: content)
        }
    }
}
#endif
