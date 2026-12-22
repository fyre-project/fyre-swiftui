import SwiftUI

extension WindowToolbarFullScreenVisibility: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "WindowToolbarFullScreenVisibility") else {
            return nil
        }

        switch name {
        case "automatic": self = .automatic
        #if os(macOS)
        case "onHover": self = .onHover
        case "visible": self = .visible
        #endif
        default: return nil
        }
    }
}
