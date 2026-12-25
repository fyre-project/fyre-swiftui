import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// How an `<ArrangementView>` arranges its parts: `style="arrangementViewStyle(.split)"`, `.overlay` or `.automatic`,
/// with `.split.axes(.vertical)` or `.overlay.axes(.horizontal)` for the directions that it may use.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum ArrangementViewStyleModifier: Sendable {
    case arrangementViewStyle(AnyArrangementViewStyle)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ArrangementViewStyleModifier: RuntimeViewModifier {
    public static var baseName: String { "arrangementViewStyle" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ArrangementViewStyleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .arrangementViewStyle(try syntax.parseUnlabeledArgument(at: 0, name: "style", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .arrangementViewStyle(let style):
            content.arrangementViewStyle(style)
        }
    }
}
#endif
