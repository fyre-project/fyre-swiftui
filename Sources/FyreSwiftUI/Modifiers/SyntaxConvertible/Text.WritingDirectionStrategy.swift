#if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
import SwiftUI

extension SwiftUICore.Text.WritingDirectionStrategy: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard case .member(let base, let name) = syntax,
              base == nil
        else { return nil }

        switch name {
        case "layoutBased":
            self = .layoutBased
        case "contentBased":
            self = .contentBased
        case "default":
            self = .default
        default:
            return nil
        }
    }
}
#endif
