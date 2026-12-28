import SwiftUI

extension NamedCoordinateSpace: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch ParsedCoordinateSpace(syntax: syntax) {
        case .named(let name): self = .named(name)
        case .scrollView(let axis?): self = .scrollView(axis: axis)
        case .scrollView(nil): self = .scrollView
        #if os(visionOS)
        case .immersiveSpace: self = .immersiveSpace
        #endif
        case .local, .global, nil: return nil
        }
    }
}
