import SwiftUI

#if os(visionOS)

/// What a hand near a view does: `handPointerBehavior(.drawing)`, or `.inactive` or `nil`.
public enum HandPointerBehaviorModifier: @unchecked Sendable {
    case handPointerBehavior(HandPointerBehavior?)
}

extension HandPointerBehaviorModifier: RuntimeViewModifier {
    public static var baseName: String { "handPointerBehavior" }

    public init(syntax: ModifierCall) throws {
        let modifier = "HandPointerBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "behavior")
        }
        self = .handPointerBehavior(
            try syntax.parseOptionalUnlabeledArgument(at: 0, name: "behavior", modifier: modifier)
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .handPointerBehavior(let behavior):
            content.handPointerBehavior(behavior)
        }
    }
}

extension HandPointerBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "HandPointerBehavior") {
        case "inactive": self = .inactive
        case "drawing": self = .drawing
        default: return nil
        }
    }
}
#endif
