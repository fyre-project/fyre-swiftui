import SwiftUI

#if !os(watchOS)
import RealityKit

/// How much room a `<RealityView>` takes: `style="realityViewLayoutBehavior(.fixedSize)"`, or `.centered`
/// or `.flexible`.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *)
public enum RealityViewLayoutBehaviorModifier: @unchecked Sendable {
    case realityViewLayoutBehavior(RealityViewLayoutOption)
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *)
extension RealityViewLayoutBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "realityViewLayoutBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "RealityViewLayoutBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .realityViewLayoutBehavior(
            try syntax.parseUnlabeledArgument(at: 0, name: "layoutOption", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .realityViewLayoutBehavior(let option):
            content.realityViewLayoutBehavior(option)
        }
    }
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *)
extension RealityViewLayoutOption: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "RealityViewLayoutOption") {
        case "flexible": self = .flexible
        case "centered": self = .centered
        case "fixedSize": self = .fixedSize
        default: return nil
        }
    }
}
#endif
