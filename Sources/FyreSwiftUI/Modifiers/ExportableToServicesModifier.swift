#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Offers a text, an address or a picture of the page to the Services menu.
///
/// A page writes `exportableToServices("item-1", onEdit: edited)`. The `edited` event has what a service has made of it.
public enum ExportableToServicesModifier: Sendable {
    case exportableToServices([FyreTransferPayload], onEdit: String?)
}

extension ExportableToServicesModifier: RuntimeViewModifier {
    public static var baseName: String { "exportableToServices" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ExportableToServicesModifier"
        try syntax.validateArguments(allowedLabels: ["onEdit"], maxUnlabeled: 1, modifier: modifier)
        self = .exportableToServices(
            try syntax.payloads(modifier: modifier),
            onEdit: try syntax.argument(named: "onEdit").map { try FyreEventName($0, modifier: modifier).rawValue }
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .exportableToServices(let payloads, let onEdit):
            let types = payloads.flatMap(\.itemProvider.registeredTypeIdentifiers).compactMap { UTType($0) }
            FyreExportSource(types: types, payloads: payloads, editEvent: onEdit, content: content)
        }
    }
}
#endif
