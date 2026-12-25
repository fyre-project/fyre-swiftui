import SwiftUI

#if os(visionOS)

/// What a hand near a view does: `handPointerBehavior(.drawing)`, or `.inactive` or `nil`.
enum HandPointerBehaviorModifier: @unchecked Sendable {
    case handPointerBehavior(HandPointerBehavior?)
}

extension HandPointerBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "handPointerBehavior" }

    init(syntax: ModifierCall) throws {
        let modifier = "HandPointerBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "behavior")
        }
        self = .handPointerBehavior(
            try syntax.parseOptionalUnlabeledArgument(at: 0, name: "behavior", modifier: modifier)
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .handPointerBehavior(let behavior):
            content.handPointerBehavior(behavior)
        }
    }
}

extension HandPointerBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "HandPointerBehavior") {
        case "inactive": self = .inactive
        case "drawing": self = .drawing
        default: return nil
        }
    }
}
#endif
