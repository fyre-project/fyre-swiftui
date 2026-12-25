import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ToolbarVerticalBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarVerticalBehavior") {
        case "automatic": self = .automatic
        case "disabled": self = .disabled
        default: return nil
        }
    }
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ToolbarVerticalCompressionBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarVerticalCompressionBehavior") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "prefersToolbarItems": self = .prefersToolbarItems
        case "prefersTabBar": self = .prefersTabBar
        #endif
        default: return nil
        }
    }
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension ToolbarItemAxisBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarItemAxisBehavior") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "horizontalOnly": self = .horizontalOnly
        case "verticalPreferred": self = .verticalPreferred
        #endif
        default: return nil
        }
    }
}
#endif
