import SwiftUI

#if compiler(>=6.4.4)
@available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *)
extension ToolbarContainerBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarContainerBehavior") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "local": self = .local
        #endif
        default: return nil
        }
    }
}
#endif
