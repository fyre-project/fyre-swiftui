import SwiftUI

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension TextInputBorderShape: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "TextInputBorderShape") {
        case "automatic": self = .automatic
        case "capsule": self = .capsule
        case "roundedRectangle": self = .roundedRectangle
        default: return nil
        }
    }
}
