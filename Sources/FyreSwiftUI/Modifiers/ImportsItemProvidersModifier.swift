#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Gives the page what the user takes with a camera nearby or gets from a service.
///
/// A page writes `importsItemProviders([.png, .jpeg], onImport: imported)`. SwiftUI only finds a type by its own name:
/// `.image` does not stand for `.png`.
public enum ImportsItemProvidersModifier: Sendable {
    case importsItemProviders([UTType], onImport: String)
}

extension ImportsItemProvidersModifier: RuntimeViewModifier {
    public static var baseName: String { "importsItemProviders" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ImportsItemProvidersModifier"
        try syntax.validateArguments(allowedLabels: ["onImport"], maxUnlabeled: 1, modifier: modifier)
        self = .importsItemProviders(
            try syntax.contentTypes(modifier: modifier),
            onImport: try syntax.argument(named: "onImport").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "itemImport"
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .importsItemProviders(let types, let onImport):
            FyreImportTarget(types: types, event: onImport, content: content)
        }
    }
}

/// Takes what comes from a service, for `importsItemProviders` and `importableFromServices`.
struct FyreImportTarget<Content: View>: View {
    /// `nil` stands for everything that a page can get.
    var types: [UTType]?
    let event: String
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element
        content.importsItemProviders(types ?? element?.typesFromServices ?? []) { providers in
            element?.receive(providers.map { [$0] }, as: event) ?? false
        }
    }
}
#endif
