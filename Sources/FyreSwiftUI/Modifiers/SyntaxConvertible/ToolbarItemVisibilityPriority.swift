import SwiftUI

@available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarItemVisibilityPriority: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarItemVisibilityPriority") {
        case "automatic": self = .automatic
        #if os(iOS) || os(macOS)
        case "low": self = .low
        case "high": self = .high
        #endif
        default: return nil
        }
    }
}
