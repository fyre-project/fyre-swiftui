import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)

/// What a drag may do: `dragConfiguration(allowMove: true)`, on macOS also with `allowDelete: true`.
@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
public enum DragConfigurationModifier: Sendable {
    case dragConfiguration(allowMove: Bool, allowDelete: Bool)
}

@available(iOS 27.0, macOS 26.0, visionOS 27.0, *)
extension DragConfigurationModifier: RuntimeViewModifier {
    public static var baseName: String { "dragConfiguration" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DragConfigurationModifier"
        #if os(macOS)
        let labels: Set<String> = ["allowMove", "allowDelete"]
        #else
        let labels: Set<String> = ["allowMove"]
        #endif
        try syntax.validateArguments(allowedLabels: labels, modifier: modifier)
        self = .dragConfiguration(
            allowMove: try syntax.parseDefaultArgument(named: "allowMove", default: false, modifier: modifier),
            allowDelete: try syntax.parseDefaultArgument(named: "allowDelete", default: false, modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .dragConfiguration(let allowMove, let allowDelete):
            #if os(macOS)
            content.dragConfiguration(DragConfiguration(allowMove: allowMove, allowDelete: allowDelete))
            #else
            content.dragConfiguration(DragConfiguration(allowMove: allowMove))
            #endif
        }
    }
}
#endif
