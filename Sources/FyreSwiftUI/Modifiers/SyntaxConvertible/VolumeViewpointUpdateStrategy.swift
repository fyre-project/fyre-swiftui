#if os(visionOS)
import SwiftUI

extension VolumeViewpointUpdateStrategy: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "VolumeViewpointUpdateStrategy") else {
            return nil
        }

        switch name {
        case "supported": self = .supported
        default: return nil
        }
    }
}
#endif
