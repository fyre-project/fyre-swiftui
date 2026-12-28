import SwiftUI

#if os(visionOS)
/// A point of the whole window, `.scene(.bottom)`, or of the element, `.parent(.trailing)`.
extension OrnamentAttachmentAnchor: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let call = syntax.callValue, call.arguments.count == 1, let point = call.unlabeledArgument(at: 0)?.expression else {
            return nil
        }
        switch call.callee.memberName(allowingBase: "OrnamentAttachmentAnchor") {
        case "scene":
            if let point = UnitPoint(syntax: point) {
                self = .scene(point)
            } else if let point = UnitPoint3D(syntax: point) {
                self = .scene(point)
            } else {
                return nil
            }
        case "parent":
            guard let point = UnitPoint3D(syntax: point) else { return nil }
            self = .parent(point)
        default: return nil
        }
    }
}
#endif
