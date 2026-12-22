import SwiftUI

public protocol RuntimeViewModifier: ViewModifier, SendableMetatype {
    nonisolated static var baseName: String { get }

    /// The arguments that take the name of an attribute, not its value: the label, or the index if there is none.
    /// They get `attr(…)` as it is written, for a ``NodeAttributeReference``.
    nonisolated static var attributeReferences: [String] { get }

    nonisolated init(syntax: ModifierCall) throws
}

public extension RuntimeViewModifier {
    nonisolated static var attributeReferences: [String] { [] }
}
