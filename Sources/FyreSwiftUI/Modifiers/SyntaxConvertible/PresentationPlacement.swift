import SwiftUI

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension PresentationPlacement: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PresentationPlacement") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "leading": self = .leading
        case "center": self = .center
        case "trailing": self = .trailing
        #endif
        default: return nil
        }
    }
}
