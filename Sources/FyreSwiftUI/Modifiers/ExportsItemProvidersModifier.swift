#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Offers something of the page to the Services menu.
///
/// A page writes `exportsItemProviders([.utf8PlainText], onExport: "item-1", onEdit: edited)`. The `edited` event has what a
/// service has made of it. SwiftUI only finds a type by its own name: `.plainText` does not stand for `.utf8PlainText`.
enum ExportsItemProvidersModifier: Sendable {
    case exportsItemProviders([UTType], onExport: [FyreTransferPayload], onEdit: String?)
}

extension ExportsItemProvidersModifier: RuntimeViewModifier {
    static var baseName: String { "exportsItemProviders" }

    init(syntax: ModifierCall) throws {
        let modifier = "ExportsItemProvidersModifier"
        try syntax.validateArguments(allowedLabels: ["onExport", "onEdit"], maxUnlabeled: 1, modifier: modifier)
        self = .exportsItemProviders(
            try syntax.contentTypes(modifier: modifier),
            onExport: try syntax.payloads(named: "onExport", modifier: modifier),
            onEdit: try syntax.argument(named: "onEdit").map { try FyreEventName($0, modifier: modifier).rawValue }
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .exportsItemProviders(let types, let payloads, let onEdit):
            FyreExportSource(types: types, payloads: payloads, editEvent: onEdit, content: content)
        }
    }
}

/// Offers something to the services, for `exportsItemProviders` and `exportableToServices`.
struct FyreExportSource<Content: View>: View {
    /// Without them, those of what the page offers.
    let types: [UTType]?
    let payloads: [FyreTransferPayload]
    let editEvent: String?
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element
        let offered = element?.isFrozen != false ? [] : element?.providers(of: payloads) ?? []
        let types = offered.isEmpty ? [] : types ?? offered.flatMap(\.registeredTypeIdentifiers).compactMap { UTType($0) }
        if let editEvent {
            content.exportsItemProviders(types) {
                element?.providers(of: payloads) ?? []
            } onEdit: { providers in
                element?.receive(providers.map { [$0] }, as: editEvent) ?? false
            }
        } else {
            content.exportsItemProviders(types) { element?.providers(of: payloads) ?? [] }
        }
    }
}
#endif
