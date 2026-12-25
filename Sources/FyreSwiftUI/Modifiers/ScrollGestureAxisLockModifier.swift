import SwiftUI

#if !os(tvOS) && compiler(>=6.4.4)
/// Whether a gesture in a view that scrolls both ways keeps to one direction:
/// `style="scrollGestureAxisLock(.directional)"`, or `.disabled` or `.automatic`.
@available(iOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
public enum ScrollGestureAxisLockModifier: Sendable {
    case scrollGestureAxisLock(ScrollGestureAxisLock)
}

@available(iOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
extension ScrollGestureAxisLockModifier: RuntimeViewModifier {
    public static var baseName: String { "scrollGestureAxisLock" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ScrollGestureAxisLockModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .scrollGestureAxisLock(try syntax.parseUnlabeledArgument(at: 0, name: "lock", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .scrollGestureAxisLock(let lock):
            content.scrollGestureAxisLock(lock)
        }
    }
}
#endif
