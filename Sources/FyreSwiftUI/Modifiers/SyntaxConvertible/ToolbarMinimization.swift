import SwiftUI

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarMinimizationBehavior") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "onScrollDown": self = .onScrollDown
        case "onScrollUp": self = .onScrollUp
        case "never": self = .never
        #endif
        default: return nil
        }
    }
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationRestoration: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarMinimizationRestoration") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "atScrollEdge": self = .atScrollEdge
        #endif
        default: return nil
        }
    }
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ToolbarMinimizationSafeAreaAdjustment: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarMinimizationSafeAreaAdjustment") {
        case "automatic": self = .automatic
        #if os(iOS)
        case "enabled": self = .enabled
        case "disabled": self = .disabled
        #endif
        default: return nil
        }
    }
}
