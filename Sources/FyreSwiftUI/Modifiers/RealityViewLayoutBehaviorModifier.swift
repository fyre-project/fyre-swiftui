import SwiftUI

#if !os(watchOS)
import RealityKit

/// How much room a `<RealityView>` takes: `style="realityViewLayoutBehavior(.fixedSize)"`, or `.centered`
/// or `.flexible`.
enum RealityViewLayoutBehaviorModifier: @unchecked Sendable {
    case realityViewLayoutBehavior(RealityViewLayoutOption)
}

extension RealityViewLayoutBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "realityViewLayoutBehavior" }

    init(syntax: ModifierCall) throws {
        let modifier = "RealityViewLayoutBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .realityViewLayoutBehavior(
            try syntax.parseUnlabeledArgument(at: 0, name: "layoutOption", modifier: modifier)
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .realityViewLayoutBehavior(let option):
            content.realityViewLayoutBehavior(option)
        }
    }
}

extension RealityViewLayoutOption: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "RealityViewLayoutOption") {
        case "flexible": self = .flexible
        case "centered": self = .centered
        case "fixedSize": self = .fixedSize
        default: return nil
        }
    }
}
#endif
