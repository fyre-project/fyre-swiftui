import SwiftUI

extension Text.AlignmentStrategy: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil
        else { return nil }

        switch name {
        case "default":
            self = .default
        case "layoutBased":
            self = .layoutBased
        case "writingDirectionBased":
            self = .writingDirectionBased
        default:
            return nil
        }
    }
}
