import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// What a drop does: `dropConfiguration(operation: .move)`, or `.copy`, `.cancel` or `.forbidden`.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum DropConfigurationModifier: Sendable {
    case dropConfiguration(operation: DropOperation)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension DropConfigurationModifier: RuntimeViewModifier {
    public static var baseName: String { "dropConfiguration" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["operation"], modifier: "DropConfigurationModifier")
        guard let operation: DropOperation = try syntax.parseOptionalArgument(
            named: "operation", modifier: "DropConfigurationModifier"
        ) else {
            throw ModifierParseError.missingRequiredArgument(
                modifier: "DropConfigurationModifier", argument: "operation"
            )
        }
        self = .dropConfiguration(operation: operation)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .dropConfiguration(let operation):
            content.dropConfiguration { _ in DropConfiguration(operation: operation) }
        }
    }
}
#endif
