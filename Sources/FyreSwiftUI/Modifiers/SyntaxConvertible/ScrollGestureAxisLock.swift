import SwiftUI

#if !os(tvOS) && compiler(>=6.4.4)
@available(iOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
extension ScrollGestureAxisLock: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ScrollGestureAxisLock") {
        case "automatic": self = .automatic
        case "directional": self = .directional
        case "disabled": self = .disabled
        default: return nil
        }
    }
}
#endif
