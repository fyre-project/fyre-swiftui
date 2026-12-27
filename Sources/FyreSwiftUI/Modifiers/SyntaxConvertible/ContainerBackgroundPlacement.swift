import SwiftUI

extension ContainerBackgroundPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ContainerBackgroundPlacement") else {
            return nil
        }

        switch name {
        #if os(iOS) || os(watchOS)
        case "navigation": self = .navigation
        #endif
        #if os(watchOS)
        case "tabView": self = .tabView
        #endif
        default: return nil
        }
    }
}
