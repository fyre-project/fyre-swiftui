import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
extension WritingToolsBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "WritingToolsBehavior") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        case "complete": self = .complete
        case "limited": self = .limited
        case "disabled": self = .disabled
        default: return nil
        }
    }
}
#endif
