import SwiftUI

#if os(iOS) && compiler(>=6.4.2)
@available(iOS 27.2, *)
extension ToolbarTitleAlignment: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarTitleAlignment") {
        case "automatic": self = .automatic
        case "leading": self = .leading
        case "center": self = .center
        default: return nil
        }
    }
}
#endif
