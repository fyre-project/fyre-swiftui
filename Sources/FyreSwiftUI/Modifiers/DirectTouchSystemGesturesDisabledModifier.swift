import SwiftUI

#if os(macOS) && compiler(>=6.4.4)
/// On a Mac display that takes touch, such as Sidecar, the gestures of the system wait:
/// `style="directTouchSystemGesturesDisabled()"`, or `(false)`.
@available(macOS 27.3, *)
public enum DirectTouchSystemGesturesDisabledModifier: Sendable {
    case directTouchSystemGesturesDisabled(Bool)
}

@available(macOS 27.3, *)
extension DirectTouchSystemGesturesDisabledModifier: RuntimeViewModifier {
    public static var baseName: String { "directTouchSystemGesturesDisabled" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DirectTouchSystemGesturesDisabledModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .directTouchSystemGesturesDisabled(
            try syntax.parseDefaultUnlabeledArgument(at: 0, name: "prefersDisabled", default: true, modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .directTouchSystemGesturesDisabled(let prefersDisabled):
            content.directTouchSystemGesturesDisabled(prefersDisabled)
        }
    }
}
#endif
