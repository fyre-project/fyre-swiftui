import SwiftUI

#if os(macOS) && compiler(>=6.4.4)
/// On a Mac display that takes touch, such as Sidecar, the gestures of the system wait:
/// `style="directTouchSystemGesturesDisabled()"`, or `(false)`.
@available(macOS 27.3, *)
enum DirectTouchSystemGesturesDisabledModifier: Sendable {
    case directTouchSystemGesturesDisabled(Bool)
}

@available(macOS 27.3, *)
extension DirectTouchSystemGesturesDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "directTouchSystemGesturesDisabled" }

    init(syntax: ModifierCall) throws {
        let modifier = "DirectTouchSystemGesturesDisabledModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .directTouchSystemGesturesDisabled(
            try syntax.parseDefaultUnlabeledArgument(at: 0, name: "prefersDisabled", default: true, modifier: modifier)
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .directTouchSystemGesturesDisabled(let prefersDisabled):
            content.directTouchSystemGesturesDisabled(prefersDisabled)
        }
    }
}
#endif
