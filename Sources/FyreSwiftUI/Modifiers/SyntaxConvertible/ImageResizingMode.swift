import SwiftUI

extension SwiftUICore.Image.ResizingMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let memberName = syntax.memberName(allowingBase: "Image.ResizingMode") else {
            return nil
        }

        switch memberName {
        case "stretch":
            self = .stretch
        case "tile":
            self = .tile
        default:
            return nil
        }
    }
}
