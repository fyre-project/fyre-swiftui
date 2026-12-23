import SwiftUI

/// Gives the page the files and texts that come from the Services menu or a camera nearby.
#if os(macOS)
@available(macOS 13.0, *)
public enum ImportableFromServicesModifier: @unchecked Sendable {
    case importableFromServices(action: String)
}

@available(macOS 13.0, *)
extension ImportableFromServicesModifier: RuntimeViewModifier {
    public static var baseName: String { "importableFromServices" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["action"], maxUnlabeled: 0, modifier: "ImportableFromServicesModifier")
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "ImportableFromServicesModifier").rawValue
        } ?? "serviceImport"
        self = .importableFromServices(action: action)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .importableFromServices(let action):
            FyreImportTarget(event: action, content: content)
        }
    }
}
#endif
