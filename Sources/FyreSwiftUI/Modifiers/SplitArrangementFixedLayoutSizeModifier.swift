import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// A part of a split arrangement keeps its ideal size: `style="splitArrangementFixedLayoutSize()"`, or only in one
/// direction, `splitArrangementFixedLayoutSize(vertical: false)`.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum SplitArrangementFixedLayoutSizeModifier: Sendable {
    case splitArrangementFixedLayoutSize(horizontal: Bool, vertical: Bool)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension SplitArrangementFixedLayoutSizeModifier: RuntimeViewModifier {
    public static var baseName: String { "splitArrangementFixedLayoutSize" }

    public init(syntax: ModifierCall) throws {
        let modifier = "SplitArrangementFixedLayoutSizeModifier"
        try syntax.validateArguments(allowedLabels: ["horizontal", "vertical"], modifier: modifier)
        self = .splitArrangementFixedLayoutSize(
            horizontal: try syntax.parseDefaultArgument(named: "horizontal", default: true, modifier: modifier),
            vertical: try syntax.parseDefaultArgument(named: "vertical", default: true, modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case let .splitArrangementFixedLayoutSize(horizontal, vertical):
            content.splitArrangementFixedLayoutSize(horizontal: horizontal, vertical: vertical)
        }
    }
}
#endif
